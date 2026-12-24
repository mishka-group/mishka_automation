# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StepChecksTest.Waits do
  @moduledoc false
  use MishkaAutomation.Evals.Grader,
    key: "probe.waits",
    label: "It answers",
    summary: "It never does.",
    runs_on: [:step]

  @impl true
  def grade(_outcome, _options, _context) do
    receive do
      :never -> MishkaAutomation.Evals.Verdict.pass("It came.")
    end
  end
end

defmodule MishkaAutomation.Engine.StepChecksTest.Judge do
  @moduledoc false
  use MishkaAutomation.Evals.Grader,
    key: "probe.judge",
    label: "The judge",
    summary: "It says no.",
    kind: :judge,
    runs_on: [:step]

  @impl true
  def grade(_outcome, _options, _context),
    do: MishkaAutomation.Evals.Verdict.fail("It reads badly.")
end

defmodule MishkaAutomation.Test.Hooks.StepGraders do
  @moduledoc false
  alias MishkaAutomation.Engine.StepChecksTest.{Judge, Waits}

  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [Waits, Judge]}}
end

defmodule MishkaAutomation.Engine.StepChecksTest do
  @moduledoc """
  The checks of a live step (#336): it goes on only when they pass, a model's step is asked to fix
  what they found as often as the site lets it, then a person decides.
  """
  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.{StepCheck, Wait}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Workflow.Definition

  @short %{"check" => "rule.length", "options" => %{"path" => "output.text", "most" => 10}}
  @tea %{"check" => "rule.holds", "options" => %{"path" => "output.text", "texts" => ["tea"]}}

  setup :automation_site

  setup do
    :ok = plug_in(:checks, MishkaAutomation.Test.Hooks.StepGraders)
    %{stand_in: AI.stand_in!()}
  end

  defp step(id, type, settings, more \\ %{}),
    do:
      Map.merge(
        %{
          "id" => id,
          "group" => id,
          "type" => type,
          "name" => "The #{id}",
          "settings" => settings
        },
        more
      )

  defp writes(checks),
    do: step("write", "ai.generate", %{"prompt" => "Write about tea."}, %{"checks" => checks})

  defp draft(write, next),
    do: %{
      "meta" => %{"name" => "Write and check"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(key <- ["write", next["id"]], do: %{"key" => key, "name" => key}),
      "steps" => [write, next],
      "pipes" => [%{"from" => "write", "to" => next["id"]}]
    }

  defp run!(ctx, write, next \\ step("after", "flow.log", %{"message" => "Done."}), attrs \\ %{}) do
    workflow =
      published_workflow!(%{project_id: ctx.project.id, draft: draft(write, next)}, opts(ctx))

    run = start_run!(Map.merge(%{workflow_id: workflow.id}, attrs), opts(ctx))
    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp answers(ctx, texts) do
    AI.provider!(ctx.stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["stand-in-small"],
      fallback: false
    )

    for text <- texts, do: AI.expect_call(ctx.stand_in, {:text, text})
    ctx
  end

  defp messages(ctx), do: JSON.encode!(AI.assert_asked(ctx.stand_in).body["messages"])

  defp verdicts(ctx, run) do
    StepCheck
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort([:round, :place])
    |> Ash.read!(opts(ctx))
    |> Enum.map(&{&1.round, &1.check, &1.status})
  end

  defp card(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open)
    |> Ash.read_one!(opts(ctx))
  end

  defp answer!(ctx, run, answer) do
    ctx |> card(run) |> MishkaAutomation.answer_wait!(answer, opts(ctx))
    drain()
    reload(ctx, run)
  end

  test "a step whose checks pass goes on, and the next card says how many did", ctx do
    ask =
      step("ask", "approval", %{"prompt" => "Good?", "answered_by" => ["user:" <> ctx.admin.id]})

    run = ctx |> answers(["Green tea"]) |> run!(writes([@short, @tea]), ask)

    assert verdicts(ctx, run) == [{1, "rule.length", :pass}, {1, "rule.holds", :pass}]
    assert %{decision: %{"chips" => chips, "review" => nil}} = card(ctx, run)
    assert "2 checks passed" in Enum.map(chips, &unmarked/1)
  end

  test "a failed check sends a model's step back with what was found, fenced, up to the site's limit",
       ctx do
    ref = watch_telemetry([[:mishka_cms, :automation_step_checks, :done]])
    run = ctx |> answers(["A long text about tea", "Tea is tea"]) |> run!(writes([@short]))

    assert run.state == :succeeded
    assert run.data["steps"]["write"]["output"]["text"] == "Tea is tea"
    assert verdicts(ctx, run) == [{1, "rule.length", :fail}, {2, "rule.length", :pass}]

    refute messages(ctx) =~ "Why you are asked again"
    second = messages(ctx)
    assert second =~ "Why you are asked again"
    assert unmarked(second) =~ "The rule is at most 10."
    assert second =~ "A long text about tea"

    assert_received {[:mishka_cms, :automation_step_checks, :done], ^ref, %{failed: 1},
                     %{went: :again, round: 1}}

    assert_received {[:mishka_cms, :automation_step_checks, :done], ^ref, %{passed: 1},
                     %{went: :go, round: 2}}
  end

  test "after the last round a person reads what was found and lets it go on, or stops it", ctx do
    limit!(ctx, 1)
    long = ["A long text about tea", "Another long text"]

    run = ctx |> answers(long) |> run!(writes([@short, @tea]))
    assert run.state == :waiting

    assert %{purpose: :review, decision: %{"review" => "checks"} = card} = card(ctx, run)
    body = unmarked(card["body"])
    assert body =~ "The step tried to fix it once."
    assert body =~ "How long it is: "
    assert body =~ "It holds a text: "
    assert unmarked(card["prompt"]) == "2 checks keep this step from going on."
    assert inspect(card["look"]) =~ "Another long text"

    done = answer!(ctx, run, %{"answer" => "approved"})
    assert done.state == :succeeded
    assert done.data["steps"]["after"]["outcome"] == "ok"

    run = ctx |> answers(long) |> run!(writes([@short]))
    stopped = answer!(ctx, run, %{"answer" => "rejected", "note" => "Too long still."})
    assert stopped.state in [:stopped, :cancelled, :failed]
    refute stopped.data["steps"]["after"]
  end

  test "a check with no answer in time holds the step and is told as unknown", ctx do
    waits = %{"check" => "probe.waits", "timeout_seconds" => 1}
    run = ctx |> answers(["Tea"]) |> run!(writes([waits]))

    assert verdicts(ctx, run) == [{1, "probe.waits", :no_result}]
    assert %{decision: card} = card(ctx, run)
    assert unmarked(card["prompt"]) == "1 check is unknown: it had no answer, so the step waits."
    assert unmarked(card["body"]) =~ "It answers: It had no answer in its 1 seconds."
  end

  test ~s("ask" asks at once, "note" only writes it down), ctx do
    asks = Map.put(@short, "when_fails", "ask")
    run = ctx |> answers(["A long text about tea"]) |> run!(writes([asks]))
    assert %{decision: %{"review" => "checks"}} = card(ctx, run)

    notes = Map.put(@short, "when_fails", "note")
    run = ctx |> answers(["A long text about tea"]) |> run!(writes([notes]))
    assert run.state == :succeeded
    assert verdicts(ctx, run) == [{1, "rule.length", :fail}]
  end

  test "a step that is no model's waits for a person at once, never done twice", ctx do
    says =
      step("write", "flow.log", %{"message" => "A long text about tea"}, %{
        "checks" => [put_in(@short, ["options", "path"], "output.message")]
      })

    run = run!(ctx, says)
    assert %{decision: %{"review" => "checks"}} = card(ctx, run)
    assert [_one] = verdicts(ctx, run)
  end

  test "a sandbox run fixes as a live one and no card holds it", ctx do
    limit!(ctx, 1)

    run =
      ctx
      |> answers(["A long text about tea", "Another long text"])
      |> run!(
        put_in(writes([@short]), ["sandbox"], %{"mode" => "run"}),
        step("after", "flow.log", %{"message" => "Done."}),
        %{sandbox: true}
      )

    assert run.state == :succeeded
    assert verdicts(ctx, run) == [{1, "rule.length", :fail}, {2, "rule.length", :fail}]
    assert card(ctx, run) == nil
  end

  test "a step with no checks adds no query", ctx do
    says = step("write", "flow.log", %{"message" => "Tea"})
    {_run, tables} = queries(fn -> run!(ctx, says) end)
    refute "mishka_automation_step_checks" in tables
  end

  test "a check that says too little, reads no step, or is a judge that would hold is refused" do
    refused = fn check ->
      {:error, [%{message: message} | _more]} = Definition.checks(%{id: "write", checks: [check]})
      unmarked(message)
    end

    assert refused.(%{"check" => "nobody.has_it"}) =~ "is not installed now"
    assert refused.(%{"check" => "rule.called", "options" => %{}}) =~ "reads an example"
    assert refused.(%{"check" => "rule.length", "options" => %{}}) =~ "does not say enough yet"
    assert refused.(%{"check" => "probe.judge"}) =~ "a model's judgement"

    assert {:ok, [%{when_fails: "ask"}]} =
             Definition.checks(%{
               id: "write",
               checks: [%{"check" => "probe.judge", "when_fails" => "ask"}]
             })
  end

  defp limit!(ctx, rounds) do
    MishkaCmsCore.Settings.put("automation.checks.fix_rounds", rounds, site_id: ctx.site.id)
    assert SiteLimits.fix_rounds(ctx.site.id) == rounds
  end
end
