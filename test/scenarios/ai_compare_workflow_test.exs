# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AICompareWorkflowTest do
  @moduledoc """
  Compare models (`ai.compare`, #261) in workflows the real engine runs, against stand-in
  providers (`MishkaAutomation.Test.AI`): three candidates, each its own provider and job
  (Writing, Fast and cheap, Hardest work), and a judge on a fourth.

    * the judge's verdict names the winner and why; each call keeps its own usage row and model
      line; the judge reads the answers by letter, never by model unless the step says so;
    * a judge that refuses with no fallback ends as `unknown`;
    * a candidate that fails is left out and named, and the others are judged;
    * a judge whose model is a candidate's is refused when the workflow is published, and at run
      time (when the job moved after publishing) before any call;
    * a crash after the candidates answered asks none of them again;
    * a judge's slow-down waits on a timer, and the wake asks only the judge;
    * a candidate's slow-down waits too, with the answers so far kept, and the wake asks only it,
      after the skill files it had read;
    * a judge's slow-down at its second ask keeps its first verdict.

  The engine's jobs are drained in the test (`MishkaAutomation.Test.Engine.drain/1`).
  """
  # The step types and the stand-ins' providers are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.{ModelJob, Run, RunEvent, Usage, Wait}
  alias MishkaAutomation.Test.AI

  @jobs ["writing", "fast_cheap", "hardest"]

  setup :automation_site

  setup ctx do
    stands =
      Map.new(@jobs ++ ["judge"], fn job ->
        stand_in = AI.stand_in!()

        %{models: models} =
          AI.provider!(stand_in,
            actor: ctx.admin,
            tenant: ctx.site.id,
            models: ["#{job}-model"],
            job: job,
            fallback: false
          )

        {job, %{stand_in: stand_in, model: models["#{job}-model"]}}
      end)

    %{stands: stands}
  end

  defp step(id, type, settings),
    do: %{"id" => id, "type" => type, "name" => id, "settings" => settings}

  defp compare(extra \\ %{}),
    do:
      step(
        "pick",
        "ai.compare",
        Map.merge(
          %{
            "candidates" => Enum.map(@jobs, &%{"job" => &1}),
            "prompt" => "Write a title for: {{input.post}}",
            "max_tokens" => 60,
            "rubric" => "The shortest clear title wins."
          },
          extra
        )
      )

  defp workflow!(ctx, steps, pipes \\ []) do
    draft = %{
      "meta" => %{"name" => "Pick a title"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => pipes
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id, input: %{"post" => "Elixir 2"}}, opts(ctx))
    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)

  defp usages(ctx, run) do
    Usage
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp expect(ctx, job, turn), do: AI.expect_call(ctx.stands[job].stand_in, turn)

  defp titles(ctx) do
    expect(ctx, "writing", {:text, "Elixir 2 is out", usage: %{in: 20, out: 5}})
    expect(ctx, "fast_cheap", {:text, "New Elixir", usage: %{in: 20, out: 3}})
    expect(ctx, "hardest", {:text, "Elixir 2: what changed", usage: %{in: 20, out: 6}})
  end

  defp verdict(winner, ranking),
    do: {:object, %{"winner" => winner, "ranking" => ranking, "why" => "It is the clearest."}}

  defp port(ctx, job), do: ctx.stands[job].stand_in.port

  defp letter_of(output, model),
    do: Enum.find_value(output["candidates"], &(&1["model"] == model && &1["letter"]))

  test "three models answer, the judge picks the scripted letter, and the output names it and why",
       ctx do
    titles(ctx)
    expect(ctx, "judge", verdict("B", ["B", "A", "C"]))

    run = run!(ctx, workflow!(ctx, [compare()]))

    assert run.state == :succeeded, inspect(run.error)
    step = run.data["steps"]["pick"]
    assert step["outcome"] == "ok"
    output = step["output"]

    assert output["judged"] == true
    assert output["why"] == "It is the clearest."
    assert output["winner"]["letter"] == "B"
    assert letter_of(output, output["winner"]["model"]) == "B"
    assert Enum.map(output["ranking"], & &1["letter"]) == ["B", "A", "C"]
    assert output["judge"] == %{"model" => "judge-model", "sees_models" => false}
    assert output["model"] == "judge-model"
    assert output["left_out"] == []

    assert Enum.sort(Enum.map(output["candidates"], & &1["model"])) ==
             ["fast_cheap-model", "hardest-model", "writing-model"]

    assert Enum.sort(Enum.map(output["candidates"], & &1["letter"])) == ["A", "B", "C"]
    assert output["usage"]["tokens_in"] >= 60

    %{body: %{"messages" => [%{"content" => asked}]}} =
      AI.assert_asked(ctx.stands["judge"].stand_in)

    asked = if is_binary(asked), do: asked, else: Enum.map_join(asked, & &1["text"])
    winner = output["winner"]
    assert asked =~ ~r/# Answer B\n<<<(\S+)\n#{Regex.escape(winner["text"])}\n\1>>>/
    assert asked =~ "Write a title for: Elixir 2"
    refute asked =~ "-model"
  end

  test "each call keeps its own usage row and model line, the judge last", ctx do
    titles(ctx)
    expect(ctx, "judge", verdict("A", ["A", "C", "B"]))

    run = run!(ctx, workflow!(ctx, [compare()]))

    keys = ctx |> usages(run) |> Enum.map(& &1.key) |> Enum.sort()
    assert keys == Enum.map(0..3, &"#{run.id}:pick:1:1:#{&1}:0")

    lines =
      RunEvent
      |> Ash.Query.filter(run_id == ^run.id and kind == "model_call")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert [_, _, _, _] = lines
    assert Enum.any?(lines, &(&1.meta["model"] == "judge-model"))
  end

  test "the judge sees which model wrote what only when the step says so", ctx do
    titles(ctx)
    expect(ctx, "judge", verdict("A", ["A", "B", "C"]))

    run = run!(ctx, workflow!(ctx, [compare(%{"judge_sees_models" => true})]))

    assert run.data["steps"]["pick"]["output"]["judge"]["sees_models"] == true

    %{body: %{"messages" => [%{"content" => asked}]}} =
      AI.assert_asked(ctx.stands["judge"].stand_in)

    asked = if is_binary(asked), do: asked, else: Enum.map_join(asked, & &1["text"])
    assert asked =~ "(writing-model)"
  end

  test "a judge that refuses with no fallback ends as unknown, never a guess", ctx do
    titles(ctx)
    expect(ctx, "judge", :refusal)

    workflow =
      workflow!(
        ctx,
        [compare(), step("told", "flow.log", %{"message" => "{{steps.pick.output.why}}"})],
        [
          %{"from" => "pick", "to" => "told", "on" => "unknown"}
        ]
      )

    run = run!(ctx, workflow)

    assert run.state == :succeeded, inspect(run.error)
    step = run.data["steps"]["pick"]
    assert step["outcome"] == "unknown"
    assert step["output"]["why"] =~ "The judge refused"
    refute Map.has_key?(step["output"], "winner")
    assert Map.has_key?(run.data["steps"], "told")
    assert length(step["output"]["candidates"]) == 3
  end

  @tag :capture_log
  test "a candidate that fails is left out and named, and the others are judged", ctx do
    expect(ctx, "writing", {:text, "Elixir 2 is out"})
    expect(ctx, "fast_cheap", {:status, 400})
    expect(ctx, "hardest", {:text, "Elixir 2: what changed"})
    expect(ctx, "judge", verdict("A", ["A", "B"]))

    run = run!(ctx, workflow!(ctx, [compare()]))

    assert run.state == :succeeded, inspect(run.error)
    output = run.data["steps"]["pick"]["output"]
    assert run.data["steps"]["pick"]["outcome"] == "ok"
    assert [left_out] = output["left_out"]
    assert left_out =~ "Fast and cheap"

    assert %{"state" => "failed", "letter" => nil} =
             Enum.find(output["candidates"], &(&1["name"] == "Fast and cheap"))

    assert Enum.map(output["ranking"], & &1["letter"]) == ["A", "B"]
    refute output["winner"]["model"] == "fast_cheap-model"
  end

  test "a judge on a compared model's model is refused when the workflow is published", ctx do
    ModelJob
    |> Ash.Query.filter(job == "hardest")
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    |> Ash.Seed.update!(%{model_id: ctx.stands["judge"].model.id})

    error = assert_raise Ash.Error.Invalid, fn -> workflow!(ctx, [compare()]) end

    assert unmarked(Exception.message(error)) =~
             ~s(Step pick: The judge must use another model than the one "Hardest work" uses.)
  end

  test "a judge that moved onto a compared model after publishing is refused before any call",
       ctx do
    workflow = workflow!(ctx, [compare()])

    ModelJob
    |> Ash.Query.filter(job == "judge")
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    |> Ash.Seed.update!(%{fallback_id: ctx.stands["writing"].model.id})

    run = run!(ctx, workflow)

    step = run.data["steps"]["pick"]
    assert step["outcome"] == "refused"

    assert unmarked(step["output"]["why"]) =~
             ~s(fall back to another model than the one "Writing")

    refute_received {:ai_stand_in, _port, _seen}
    assert usages(ctx, run) == []
  end

  @tag :capture_log
  test "a crash after the candidates answered asks none of them again", ctx do
    titles(ctx)
    expect(ctx, "judge", verdict("C", ["C", "B", "A"]))

    workflow = workflow!(ctx, [compare()])
    run = start_run!(%{workflow_id: workflow.id, input: %{"post" => "Elixir 2"}}, opts(ctx))

    :ok = crash_after_step(run, ctx.admin)
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded, inspect(run.error)
    assert run.data["steps"]["pick"]["output"]["winner"]["letter"] == "C"

    for job <- @jobs do
      port = port(ctx, job)
      assert_received {:ai_stand_in, ^port, _first}
      refute_received {:ai_stand_in, ^port, _second}
    end

    assert length(usages(ctx, run)) == 4
  end

  test "a judge's slow-down waits on a timer, and the wake asks only the judge", ctx do
    titles(ctx)
    expect(ctx, "judge", {:status, 429, [{"retry-after", "7"}]})
    expect(ctx, "judge", verdict("A", ["A", "B", "C"]))

    run = run!(ctx, workflow!(ctx, [compare()]))
    assert run.state == :waiting

    wait =
      Enum.find(Ash.read!(Wait, tenant: ctx.site.id, authorize?: false), &(&1.run_id == run.id))

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_waits SET until = now() WHERE id = $1",
      [Ecto.UUID.dump!(wait.id)]
    )

    drain(scheduled: true)
    run = reload(ctx, run)
    assert run.state == :succeeded, inspect(run.error)
    assert run.data["steps"]["pick"]["output"]["winner"]["letter"] == "A"

    for job <- @jobs do
      port = port(ctx, job)
      assert_received {:ai_stand_in, ^port, _first}
      refute_received {:ai_stand_in, ^port, _second}
    end
  end

  test "with a skill, each candidate sends its SKILL.md, the judge none, a skill's turns apart",
       ctx do
    skill_md =
      "---\nname: title-rules\ndescription: A step writes a title.\n---\nKeep it under six words. See examples/good.md."

    %{
      files: [
        %{path: "SKILL.md", text: skill_md},
        %{path: "examples/good.md", text: "Elixir 2 is out"}
      ]
    }
    |> MishkaAutomation.create_skill!(opts(ctx))
    |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, opts(ctx))

    titles(ctx)
    expect(ctx, "judge", verdict("A", ["A", "B", "C"]))

    run = run!(ctx, workflow!(ctx, [compare(%{"skills" => ["title-rules"]})]))
    assert run.state == :succeeded, inspect(run.error)

    for job <- @jobs do
      %{body: body} = AI.assert_asked(ctx.stands[job].stand_in)
      assert system_text(body) =~ "Keep it under six words."
    end

    %{body: judged} = AI.assert_asked(ctx.stands["judge"].stand_in)
    refute system_text(judged) =~ "Keep it under six words."
    refute Enum.any?(judged["tools"] || [], &(&1["name"] == "read_skill_file"))

    turns = 1 + MishkaAutomation.AI.Skills.most_reads()
    keys = ctx |> usages(run) |> Enum.map(& &1.key) |> Enum.sort()
    assert keys == Enum.sort(Enum.map(0..3, &"#{run.id}:pick:1:1:#{&1 * turns}:0"))

    assert [%{skill_slug: "title-rules", state: :loaded}] =
             MishkaAutomation.SkillUse
             |> Ash.Query.filter(run_id == ^run.id)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp system_text(%{"system" => system}) when is_binary(system), do: system

  defp system_text(%{"system" => blocks}) when is_list(blocks),
    do: Enum.map_join(blocks, &(&1["text"] || ""))

  defp system_text(_body), do: ""

  test "a candidate's slow-down waits with the answers kept, and the wake asks only it before the judge",
       ctx do
    expect(ctx, "writing", {:text, "Elixir 2 is out", usage: %{in: 20, out: 5}})
    expect(ctx, "fast_cheap", {:status, 429, [{"retry-after", "7"}]})
    expect(ctx, "fast_cheap", {:text, "New Elixir", usage: %{in: 20, out: 3}})
    expect(ctx, "judge", verdict("B", ["B", "A"]))

    two = compare(%{"candidates" => [%{"job" => "writing"}, %{"job" => "fast_cheap"}]})
    run = run!(ctx, workflow!(ctx, [two]))
    assert run.state == :waiting
    assert usages(ctx, run) |> Enum.map(& &1.key) == ["#{run.id}:pick:1:1:0:0"]

    writing = port(ctx, "writing")
    fast = port(ctx, "fast_cheap")
    judge = port(ctx, "judge")
    assert_received {:ai_stand_in, ^writing, _answered}
    assert_received {:ai_stand_in, ^fast, _slowed}
    refute_received {:ai_stand_in, ^judge, _too_soon}

    wait =
      Enum.find(Ash.read!(Wait, tenant: ctx.site.id, authorize?: false), &(&1.run_id == run.id))

    assert DateTime.after?(wait.until, DateTime.utc_now())

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_waits SET until = now() WHERE id = $1",
      [Ecto.UUID.dump!(wait.id)]
    )

    drain(scheduled: true)
    run = reload(ctx, run)
    assert run.state == :succeeded, inspect(run.error)

    output = run.data["steps"]["pick"]["output"]
    assert output["judged"] == true
    assert output["left_out"] == []
    assert Enum.map(output["candidates"], & &1["state"]) == ["answered", "answered"]
    assert output["winner"]["letter"] == "B"

    assert_received {:ai_stand_in, ^fast, _answered}
    assert_received {:ai_stand_in, ^judge, _judged}
    refute_received {:ai_stand_in, ^writing, _again}
    refute_received {:ai_stand_in, ^fast, _third}

    keys = ctx |> usages(run) |> Enum.map(& &1.key) |> Enum.sort()

    assert keys == [
             "#{run.id}:pick:1:1:0:0",
             "#{run.id}:resume:pick:1:1:6:0",
             "#{run.id}:resume:s1:pick:1:1:8:0"
           ]
  end

  test "a candidate that read a skill file before its slow-down goes on after it on the wake: three asks, one read",
       ctx do
    skill_md =
      "---\nname: title-rules\ndescription: A step writes a title.\n---\nKeep it under six words. See examples/good.md."

    %{
      files: [
        %{path: "SKILL.md", text: skill_md},
        %{path: "examples/good.md", text: "Elixir 2 is out"}
      ]
    }
    |> MishkaAutomation.create_skill!(opts(ctx))
    |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, opts(ctx))

    read =
      {:tool_call, "read_skill_file", %{"skill" => "title-rules", "path" => "examples/good.md"}}

    expect(ctx, "writing", {:text, "Elixir 2 is out", usage: %{in: 20, out: 5}})
    expect(ctx, "fast_cheap", read)
    expect(ctx, "fast_cheap", {:status, 429, [{"retry-after", "7"}]})
    expect(ctx, "fast_cheap", {:text, "New Elixir", usage: %{in: 20, out: 3}})
    expect(ctx, "judge", verdict("B", ["B", "A"]))

    two =
      compare(%{
        "candidates" => [%{"job" => "writing"}, %{"job" => "fast_cheap"}],
        "skills" => ["title-rules"]
      })

    run = run!(ctx, workflow!(ctx, [two]))
    assert run.state == :waiting

    wait =
      Enum.find(Ash.read!(Wait, tenant: ctx.site.id, authorize?: false), &(&1.run_id == run.id))

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_waits SET until = now() WHERE id = $1",
      [Ecto.UUID.dump!(wait.id)]
    )

    drain(scheduled: true)
    run = reload(ctx, run)
    assert run.state == :succeeded, inspect(run.error)
    assert run.data["steps"]["pick"]["output"]["winner"]["letter"] == "B"

    fast = port(ctx, "fast_cheap")
    assert_received {:ai_stand_in, ^fast, _read}
    assert_received {:ai_stand_in, ^fast, %{body: slowed}}
    assert_received {:ai_stand_in, ^fast, %{body: woken}}
    refute_received {:ai_stand_in, ^fast, _fourth}
    assert woken["messages"] == slowed["messages"]
    assert inspect(woken["messages"]) =~ "The file examples/good.md of the skill title-rules"

    # The read's tokens are in the candidate's count, and its use names the file.
    candidates = run.data["steps"]["pick"]["output"]["candidates"]
    assert %{"tokens_in" => 32, "tokens_out" => 8} = Enum.at(candidates, 1)

    assert [%{files_read: ["examples/good.md"]}] =
             MishkaAutomation.SkillUse
             |> Ash.Query.filter(run_id == ^run.id)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    turns = 1 + MishkaAutomation.AI.Skills.most_reads()
    keys = ctx |> usages(run) |> Enum.map(& &1.key) |> Enum.sort()

    assert keys ==
             [
               "#{run.id}:pick:1:1:0:0",
               "#{run.id}:pick:1:1:#{turns}:0",
               "#{run.id}:resume:pick:1:1:#{6 * turns + 1}:0",
               "#{run.id}:resume:s1:pick:1:1:#{8 * turns}:0"
             ]
  end

  test "a judge slowed down at its second ask keeps its first verdict, which is billed once",
       ctx do
    titles(ctx)
    expect(ctx, "judge", verdict("B", ["B", "B", "B"]))
    expect(ctx, "judge", {:status, 429, [{"retry-after", "7"}]})
    expect(ctx, "judge", verdict("A", ["A", "B", "C"]))

    run = run!(ctx, workflow!(ctx, [compare()]))
    assert run.state == :waiting

    wait =
      Enum.find(Ash.read!(Wait, tenant: ctx.site.id, authorize?: false), &(&1.run_id == run.id))

    assert DateTime.after?(wait.until, DateTime.utc_now())

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_waits SET until = now() WHERE id = $1",
      [Ecto.UUID.dump!(wait.id)]
    )

    drain(scheduled: true)
    run = reload(ctx, run)
    assert run.state == :succeeded, inspect(run.error)
    output = run.data["steps"]["pick"]["output"]
    assert output["judged"] == true
    assert output["winner"]["letter"] == "A"

    judge = port(ctx, "judge")
    assert_received {:ai_stand_in, ^judge, _first}
    assert_received {:ai_stand_in, ^judge, %{body: slowed}}
    assert_received {:ai_stand_in, ^judge, %{body: woken}}
    refute_received {:ai_stand_in, ^judge, _fourth}
    # The same second ask, its fence's mark new: the verdict that did not fit, and why.
    assert [_question, %{"role" => "assistant"}, %{"role" => "user"}] = woken["messages"]
    assert tl(woken["messages"]) == tl(slowed["messages"])

    keys = ctx |> usages(run) |> Enum.map(& &1.key) |> Enum.sort()
    first = Enum.map(0..3, &"#{run.id}:pick:1:1:#{&1}:0")
    assert keys == first ++ ["#{run.id}:resume:pick:1:1:9:0"]

    lines =
      RunEvent
      |> Ash.Query.filter(run_id == ^run.id and kind == "model_call")
      |> Ash.count!(tenant: ctx.site.id, authorize?: false)

    assert lines == 5
  end
end
