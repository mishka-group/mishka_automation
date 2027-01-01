# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ChecksToolsTest do
  @moduledoc """
  The hub's tools of Checks and learning (#420): an agent reads the packs, what the checks found and how it was
  fixed, the week's numbers and a lesson, and proposes one that waits for a person. Nobody hears of what
  they may not read, and no tool decides what a person decides.

  Not async: the engine's jobs are every test's.
  """
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  import MishkaAutomation.Test.Knowledge, only: [share_request: 1]
  import MishkaAutomation.Test.Lessons, only: [evidence: 1]

  alias MishkaAutomation.CodingTask
  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.KnowledgeNote
  alias MishkaAutomation.Learning.Lessons
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Test.AI
  alias MishkaCmsCore.Install.Extensions

  @reads ~w(checks.finding checks.findings checks.packs checks.week lessons.active lessons.read)
  @shop "github.com/octo/shop"
  @short %{"check" => "rule.length", "options" => %{"path" => "output.text", "most" => 10}}
  @lesson "Write two words at most, as the box of the page holds no more."
  @why "The long text failed the check of the length, the short one passed."

  setup :automation_site

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["stand-in-small"],
      fallback: false
    )

    MishkaCmsCore.Settings.put("automation.checks.fix_rounds", 1, site_id: ctx.site.id)
    assert SiteLimits.fix_rounds(ctx.site.id) == 1

    for text <- ["A long text about tea", "Green tea"],
        do: AI.expect_call(stand_in, {:text, text})

    draft = %{
      "meta" => %{"name" => "Write and check"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "write", "name" => "Write"}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "write",
          "type" => "ai.generate",
          "name" => "Write",
          "settings" => %{"prompt" => "Write about tea."},
          "checks" => [@short]
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    %{workflow: workflow, run: run}
  end

  defp person(ctx, permissions, opts \\ []),
    do: create_user_with_permissions!(permissions, site_id: Keyword.get(opts, :site, ctx.site.id))

  defp ask(user, ctx, tool, input),
    do:
      user
      |> caller(ctx.site.id, read_only: tool in @reads)
      |> call_tool(tool, %{"input" => input})

  defp told(user, ctx, tool, input \\ %{}), do: user |> ask(ctx, tool, input) |> assert_allowed()

  defp propose(user, ctx, change \\ %{}) do
    input = %{"run_id" => ctx.run.id, "step_id" => "write", "text" => @lesson, "why" => @why}
    ask(user, ctx, "lessons.propose", Map.merge(input, change))
  end

  test "what a check found is read with how it was fixed, as the person and nobody else", ctx do
    reader = person(ctx, ["admin:dashboard:automation:*"])
    assert %{"findings" => [], "next" => nil} = told(reader, ctx, "checks.findings")

    fixed = %{"state" => "fixed", "workflow_id" => ctx.workflow.id}
    assert %{"findings" => [row]} = told(reader, ctx, "checks.findings", fixed)
    run = ctx.run.id

    assert %{"id" => id, "state" => "fixed", "fixed_in_round" => 2, "run_id" => ^run} = row
    assert %{"step" => "write", "workflow" => "Write and check", "said" => "" <> _said} = row

    assert %{"rounds" => [%{"round" => 1, "status" => "fail"}, %{"status" => "pass"}]} =
             told(reader, ctx, "checks.finding", %{"id" => id})

    # The master of the call's site reads the same.
    master = create_user_with_permissions!(["*"], [])
    assert %{"findings" => [%{"id" => ^id}]} = told(master, ctx, "checks.findings", fixed)

    # A person who opens the page and may read no finding gets none, as an id that is not there.
    page_only = person(ctx, ["admin:dashboard:automation:checks"])
    answers = for user <- [page_only], do: ask(user, ctx, "checks.finding", %{"id" => id})
    missing = ask(reader, ctx, "checks.finding", %{"id" => Ash.UUID.generate()})
    for answer <- [missing | answers], do: assert({:failed, _not_found} = answer)

    nobody = person(ctx, ["admin:dashboard:runtime:page"])
    for tool <- @reads, do: nobody |> ask(ctx, tool, %{"id" => id}) |> assert_denied()
  end

  test "the packs say what each check does and did, a page at a time; the week stands beside the one before",
       ctx do
    assert %{"packs" => [pack | _more], "days" => 30} = told(ctx.admin, ctx, "checks.packs")
    assert %{"key" => key, "on" => true, "checks" => [check | _others]} = pack

    for field <- ~w(id name from when_fails security asked failed repaired found overruled),
        do: assert(is_map_key(check, field), field)

    assert %{"packs" => [%{"key" => ^key}], "next" => nil} =
             told(ctx.admin, ctx, "checks.packs", %{"pack" => key})

    assert %{"this_week" => week, "week_before" => before} = told(ctx.admin, ctx, "checks.week")
    assert %{"first" => %{"of" => 1, "passed" => 0}, "repaired" => 1} = week
    assert %{"first" => %{"of" => 0}} = before
  end

  test "a lesson an agent proposes waits for a person, once for the same words, with what showed it",
       ctx do
    assert %{"id" => id, "state" => "proposed", "already_there" => false} =
             ctx.admin |> propose(ctx) |> assert_allowed()

    assert %{"id" => ^id, "already_there" => true} =
             ctx.admin |> propose(ctx) |> assert_allowed()

    assert [%{id: ^id, text: @lesson, source: source}] = Lessons.rows(ctx.admin, :proposed)
    assert source =~ "An agent proposed it from run"
    assert source =~ @why

    assert %{"state" => "proposed", "text" => @lesson, "step" => "write"} =
             told(ctx.admin, ctx, "lessons.read", %{"id" => id})

    note = Ash.get!(KnowledgeNote, id, opts(ctx))
    assert note.state == :needs_approval

    assert [%{kind: :agent, step_id: "write", outside: false, run_id: run_id}] =
             evidence(%{note_id: id, site_id: ctx.site.id})

    assert run_id == ctx.run.id
  end

  test "the lessons of a place are read in the words its steps get, once a person approved them",
       ctx do
    at_step = %{"workflow_id" => ctx.workflow.id, "step_id" => "write"}

    reads = fn place ->
      for l <- told(ctx.admin, ctx, "lessons.active", place)["lessons"], do: l["text"]
    end

    %{"id" => of_shop} = worked_on!(ctx, @shop) && ctx.admin |> propose(ctx) |> assert_allowed()
    for_all = "Name the shop as the site does, in every text."
    %{"id" => of_all} = ctx.admin |> propose(ctx, %{"text" => for_all}) |> assert_allowed()
    assert reads.(at_step) == []

    # It came from work on a repository, so it may be approved for that alone.
    approve!(ctx, of_shop, :repository)
    approve!(ctx, of_all, :project)

    assert %{"lessons" => [only], "left_out" => [], "limit" => %{"letters" => _most}} =
             told(ctx.admin, ctx, "lessons.active", at_step)

    assert %{"id" => ^of_all, "version" => 1, "reach" => "project", "text" => ^for_all} = only
    assert reads.(%{}) == []

    for place <- [%{"workflow_id" => ctx.workflow.id}, %{"project_id" => ctx.project.id}],
        do: assert(reads.(Map.put(place, "repository", @shop)) == [@lesson, for_all])

    # A place that is not there, or is only half named, is said so.
    for place <- [
          %{"workflow_id" => Ash.UUID.generate()},
          %{"project_id" => Ash.UUID.generate()},
          %{"step_id" => "write"},
          %{"repository" => @shop}
        ],
        do: assert({:failed, _why} = ask(ctx.admin, ctx, "lessons.active", place))

    page_only = person(ctx, ["admin:dashboard:automation:checks"])
    assert {:failed, _not_found} = ask(page_only, ctx, "lessons.active", at_step)
  end

  defp approve!(ctx, id, scope) do
    place = id |> Lessons.places(ctx.admin) |> Enum.find(&(&1.scope == scope))
    request = share_request(%{id: id, site_id: ctx.site.id})
    {:ok, _yes} = Lessons.approve(request.id, place.value, ctx.admin)
  end

  # The step's work as a coding agent's, on a repository.
  defp worked_on!(ctx, repository) do
    CodingTask
    |> Ash.Changeset.for_create(
      :for_step,
      %{
        title: "Write it",
        project_id: ctx.project.id,
        repository: "octo/shop",
        repository_key: repository,
        run_id: ctx.run.id,
        step_id: "write",
        step_key: "write",
        visit: 1
      },
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  test "a lesson needs a live run and its step, and room among those that wait", ctx do
    for change <- [
          %{"step_id" => "gone"},
          %{"run_id" => Ash.UUID.generate()},
          %{"text" => "Short"}
        ],
        do: assert({:failed, _why} = propose(ctx.admin, ctx, change))

    for n <- 1..5,
        do: ctx.admin |> propose(ctx, %{"text" => "#{@lesson} #{n}"}) |> assert_allowed()

    assert {:failed, _full} = propose(ctx.admin, ctx)

    # A person who may only read, and a key that may only read.
    reader = person(ctx, ["admin:dashboard:automation:checks"])
    reader |> propose(ctx) |> assert_denied()

    ctx.admin
    |> caller(ctx.site.id, read_only: true)
    |> call_tool("lessons.propose", %{"input" => %{}})
    |> assert_denied()
  end

  test "the group holds the reads and one proposal: nothing a person decides", ctx do
    held = ctx.admin |> caller(ctx.site.id, read_only: false) |> Catalog.for("checks")

    assert Enum.sort(Enum.map(held, & &1.name)) ==
             Enum.sort(["lessons.propose", "runs.read", "workflows.read" | @reads])

    assert for(%{risk: risk, name: name} <- held, risk != :read, do: name) == ["lessons.propose"]
  end
end
