# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AISkillsWorkflowTest do
  @moduledoc """
  Skills (#262) in workflows the real engine runs, against the stand-in provider
  (`MishkaAutomation.Test.AI`):

    * a blog desk: Generate names the skill `house-style`; its `SKILL.md` is in the
      call's stable prefix, the same bytes in two runs, and each run keeps one use row;
    * the model asks for a file `SKILL.md` names and gets it as the call's next turn, with its
      own usage row; a file `SKILL.md` does not name is never sent;
    * a typed step asked once more after a skill's read keeps a usage row for each call;
    * a step naming a skill its site does not have fails at once, asking no model;
    * a run keeps the version live when it started, and the next one gets the new one (#65); a
      skill turned off is sent to no run, one that has started too, and the step goes on;
    * the Library lists the site's skills with the steps that used them and the share of their
      runs that loaded them.

  The engine's jobs are drained in the test (`MishkaAutomation.Test.Engine.drain/1`).
  """
  # The step types and the stand-in's provider are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.AI.Skills, as: AISkills
  alias MishkaAutomation.{Run, Skills, SkillUse, Usage}
  alias MishkaAutomation.Skills.Uses
  alias MishkaAutomation.Test.AI

  @skill_md """
  ---
  name: house-style
  description: A step writes or edits a post for the blog.
  ---
  Write short sentences and no headings.
  Before a long post, read examples/good-post.md.
  """

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      prices: %{"stand-in-small" => {Decimal.new(1), Decimal.new(5)}}
    )

    skill =
      %{
        title: "House style",
        files: [
          %{path: "SKILL.md", text: @skill_md},
          %{path: "examples/good-post.md", text: "A good post: three short paragraphs."},
          %{path: "notes/private.md", text: "Nothing names this file."}
        ]
      }
      |> MishkaAutomation.create_skill!(opts(ctx))
      |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, opts(ctx))

    %{stand_in: stand_in, skill: skill}
  end

  defp step(id, type, settings),
    do: %{"id" => id, "type" => type, "name" => id, "settings" => settings}

  defp workflow!(ctx, steps) do
    draft = %{
      "meta" => %{"name" => "Blog desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => []
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp draft!(ctx, skills \\ ["house-style"]) do
    workflow!(ctx, [
      step("draft", "ai.generate", %{
        "instructions" => "You write posts.",
        "prompt" => "Write about {{input.topic}}",
        "skills" => skills,
        "max_tokens" => 200
      })
    ])
  end

  defp run!(ctx, workflow, input) do
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
  end

  defp uses(ctx, run) do
    SkillUse
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp usages(ctx, run) do
    Usage
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp system(%{"system" => system}) when is_binary(system), do: system

  defp system(%{"system" => blocks}) when is_list(blocks),
    do: Enum.map_join(blocks, &Map.get(&1, "text", ""))

  test "a step with a skill sends its SKILL.md in the stable prefix and keeps one use a run",
       ctx do
    ref = watch_telemetry([Uses.loaded_event()])
    workflow = draft!(ctx)

    runs =
      for topic <- ["tea", "coffee"] do
        AI.expect_call(ctx.stand_in, {:text, "A short post about #{topic}."})
        run!(ctx, workflow, %{"topic" => topic})
      end

    first = AI.assert_asked(ctx.stand_in).body
    second = AI.assert_asked(ctx.stand_in).body

    assert system(first) =~ "You write posts."
    assert system(first) =~ "## Skill house-style"
    assert system(first) =~ "When it applies: A step writes or edits a post for the blog."
    assert system(first) =~ "Write short sentences and no headings."
    assert system(first) =~ "examples/good-post.md (example)"
    refute system(first) =~ "notes/private.md"
    refute system(first) =~ "tea"
    assert system(first) == system(second)
    assert [%{"name" => "read_skill_file"}] = first["tools"]

    for run <- runs do
      assert run.state == :succeeded

      assert [%{skill_slug: "house-style", state: :loaded, files_read: [], version: 1} = use] =
               uses(ctx, run)

      assert use.skill_id == ctx.skill.id
      assert use.step_key == "#{run.workflow_id}:draft"
      assert use.tokens == Skills.tokens(@skill_md)

      assert_receive {[:mishka_cms, :automation_skill, :loaded], ^ref, %{tokens: _},
                      %{run_id: run_id}}

      assert run_id == run.id
    end
  end

  test "the model reads a file SKILL.md names as one more turn, and never one it does not name",
       ctx do
    ref = watch_telemetry([Uses.read_event()])

    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "read_skill_file",
       %{"skill" => "house-style", "path" => "examples/good-post.md"}}
    )

    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "read_skill_file", %{"skill" => "house-style", "path" => "notes/private.md"}}
    )

    AI.expect_call(ctx.stand_in, {:text, "Three short paragraphs about tea."})

    run = run!(ctx, draft!(ctx), %{"topic" => "tea"})

    assert run.state == :succeeded
    assert run.data["steps"]["draft"]["output"]["text"] == "Three short paragraphs about tea."

    _first = AI.assert_asked(ctx.stand_in)
    read = AI.assert_asked(ctx.stand_in).body
    refused = AI.assert_asked(ctx.stand_in).body

    told = read["messages"] |> List.last() |> Map.fetch!("content") |> to_string()
    assert told =~ "A good post: three short paragraphs."

    never = refused["messages"] |> List.last() |> Map.fetch!("content") |> to_string()
    assert never =~ "cannot be read"
    refute never =~ "Nothing names this file."

    assert [%{files_read: ["examples/good-post.md"]} = use] = uses(ctx, run)

    assert use.tokens ==
             Skills.tokens(@skill_md) + Skills.tokens("A good post: three short paragraphs.")

    assert_receive {[:mishka_cms, :automation_skill, :read], ^ref, _measurements,
                    %{skill: "house-style", path: "examples/good-post.md"}}

    refute_receive {[:mishka_cms, :automation_skill, :read], ^ref, _measurements,
                    %{path: "notes/private.md"}}

    keys = ctx |> usages(run) |> Enum.map(& &1.key)
    assert keys == for(turn <- 0..2, do: "#{run.id}:draft:1:1:#{turn}:0")
  end

  test "a typed step asked once more after a read keeps a usage row for each call", ctx do
    labels = [
      %{"key" => "post", "means" => "A blog post."},
      %{"key" => "note", "means" => "A short note."}
    ]

    workflow =
      workflow!(ctx, [
        step("sort", "ai.classify", %{
          "prompt" => "{{input.text}}",
          "labels" => labels,
          "skills" => ["house-style"]
        })
      ])

    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "read_skill_file",
       %{"skill" => "house-style", "path" => "examples/good-post.md"}}
    )

    AI.expect_call(ctx.stand_in, {:object, %{"label" => "poem", "why" => "x", "confidence" => 9}})

    AI.expect_call(
      ctx.stand_in,
      {:object, %{"label" => "post", "why" => "Long.", "confidence" => 80}}
    )

    run = run!(ctx, workflow, %{"text" => "Three paragraphs."})

    assert run.data["steps"]["sort"]["outcome"] == "post"
    keys = ctx |> usages(run) |> Enum.map(& &1.key) |> Enum.sort()
    assert length(Enum.uniq(keys)) == 3
    assert "#{run.id}:sort:1:1:#{1 + AISkills.most_reads()}:0" in keys
    assert [%{files_read: ["examples/good-post.md"]}] = uses(ctx, run)
  end

  test "a step naming a skill its site does not have fails at once and asks no model", ctx do
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    %{
      files: [%{path: "SKILL.md", text: String.replace(@skill_md, "house-style", "secret-style")}]
    }
    |> MishkaAutomation.create_skill!(actor: admin, tenant: other.id)
    |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, actor: admin, tenant: other.id)

    run = run!(ctx, draft!(ctx, ["secret-style"]), %{"topic" => "tea"})

    assert run.state == :failed
    assert [%{attempt: 1, state: :failed}] = step_runs(run, opts(ctx))
    refute_received {:ai_stand_in, _port, _seen}
  end

  test "a new version changes the next run and not the one that has started; off reaches both",
       ctx do
    workflow = draft!(ctx)

    start = fn ->
      start_run!(%{workflow_id: workflow.id, input: %{"topic" => "tea"}}, opts(ctx))
    end

    ended = fn run ->
      AI.expect_call(ctx.stand_in, {:text, "A post."})
      drain()
      assert %{state: :succeeded} = Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
      [use] = uses(ctx, run)
      {system(AI.assert_asked(ctx.stand_in).body), {use.version, use.state, use.tokens}}
    end

    running = start.()
    files = [%{path: "SKILL.md", text: String.replace(@skill_md, "short", "long")}]

    skill =
      ctx.skill
      |> MishkaAutomation.new_skill_version!(%{files: files}, opts(ctx))
      |> MishkaAutomation.skill_go_live!(2, %{unchecked: true}, opts(ctx))

    assert {sent, {1, :loaded, _tokens}} = ended.(running)
    assert sent =~ "Write short sentences"
    assert {sent, {2, :loaded, _tokens}} = ended.(start.())
    assert sent =~ "Write long sentences"

    running = start.()
    MishkaAutomation.turn_skill_off!(skill, "Out of date", opts(ctx))
    assert {sent, {2, :off, 0}} = ended.(running)
    assert sent =~ "You write posts."
    refute sent =~ "house-style"

    page = MishkaAutomation.Skills.Page
    {:ok, read} = page.read("house-style", ctx.admin)
    assert %{runs: 3, loaded: 2, workflows: 1} = page.counts(read, ctx.admin)

    assert [%{state: :off, step_name: "draft", workflow_name: "Blog desk"} | _older] =
             page.lately(read, ctx.admin)

    assert %{steps: [%{share: 67, draft_only?: false}]} = page.used_by(read, ctx.admin)
  end

  test "the Library lists the site's skills with the steps that used them and their runs' share",
       ctx do
    AI.expect_call(ctx.stand_in, {:text, "A post."})
    run!(ctx, draft!(ctx), %{"topic" => "tea"})

    # Beside the skills an extension brings, such as the URL template's.
    assert [card] = Enum.filter(Skills.library(ctx.site.id).cards, &(&1.source == :site))

    assert %{id: "house-style", title: "House style", cat: "writing", steps: 1, pct: 100} = card
    assert card.files == 3
    assert card.tokens > 0
    assert card.when == "A step writes or edits a post for the blog."
    refute card.draft?
  end
end
