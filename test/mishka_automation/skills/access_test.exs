# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Skills.AccessTest do
  @moduledoc """
  "Who may use it" of a skill (#65, `MishkaAutomation.Skills.Access`): kept for some projects or
  for the workflows of one person, it cannot be picked by, nor published in, another workflow; one
  whose live version names it goes on running, publishes again, and its Audit says so. The default
  keeps nobody out and costs one query. A project of another site is refused.
  """
  # The stand-in's provider kind is a plugin on a global event; serve_localhost!/1 caches the site.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Builder.{Publishing, Shelf}
  alias MishkaAutomation.Run
  alias MishkaAutomation.Skills.Access
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Test.Case
  alias MishkaAutomationWeb.{AI.StepAudit, Builder.Document, Routes}
  alias MishkaCmsBuilder.Graph

  doctest Access

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    master = create_user_with_permissions!(["*"])

    %{
      stand_in: stand_in,
      shop: create_project!(%{name: "Shop"}, opts(ctx)),
      conn: log_in(build_conn_for_host(), ctx.admin),
      master_conn: log_in(build_conn_for_host(), master)
    }
  end

  defp skill!(ctx, kept) do
    %{
      title: "House style",
      files: [
        %{path: "SKILL.md", text: "---\nname: house-style\ndescription: A post.\n---\nBe short."}
      ]
    }
    |> Map.merge(kept)
    |> MishkaAutomation.create_skill!(opts(ctx))
    |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, opts(ctx))
  end

  defp keep!(ctx, skill, kept) do
    MishkaAutomation.new_skill_version!(
      skill,
      Map.merge(
        %{files: [%{path: "SKILL.md", text: "---\nname: house-style\ndescription: A.\n---\nB."}]},
        kept
      ),
      opts(ctx)
    )
  end

  defp draft(prompt \\ "Write.") do
    %{
      "meta" => %{"name" => "Desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "Desk"}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "g",
          "type" => "ai.generate",
          "name" => "Write",
          "settings" => %{"prompt" => prompt, "skills" => ["house-style"]}
        }
      ]
    }
  end

  defp hand(names) do
    %{
      "id" => "hand",
      "group" => "g",
      "type" => "agent.session",
      "name" => "Hand over",
      "settings" => %{"task" => "Name a city", "skills" => names}
    }
  end

  # Tried once, so its skill is all that can hold it.
  defp workflow!(ctx, project) do
    workflow = create_workflow!(%{project_id: project.id, draft: draft()}, opts(ctx))
    start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx))
    workflow
  end

  defp publish(ctx, workflow),
    do: Publishing.publish(%{}, %{"note" => nil}, %{id: workflow.id, actor: ctx.admin})

  defp item(ctx, workflow) do
    workflow
    |> Ash.load!([:to_do], opts(ctx))
    |> Map.get(:to_do)
    |> Enum.find(&(&1.key == "skills"))
  end

  defp audit(ctx, workflow, draft \\ draft(), rule \\ "ai_skill_kept") do
    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()

    graph
    |> Graph.dump()
    |> StepAudit.findings(%{actor: ctx.admin, site_id: ctx.site.id, id: workflow.id})
    |> Enum.filter(&(&1.rule == rule))
  end

  defp held(ctx, workflow) do
    :skills
    |> Shelf.read(ctx.site.id, ctx.admin, workflow_id: workflow && workflow.id)
    |> Enum.find(&(&1.name == "house-style"))
    |> Map.get(:held)
  end

  test "kept for a project, no other project's workflow picks or publishes it", ctx do
    skill = skill!(ctx, %{who: :projects, project_ids: [ctx.shop.id]})
    assert %{who: :projects, owner_id: nil} = skill
    ours = workflow!(ctx, ctx.shop)
    other = workflow!(ctx, ctx.project)

    assert held(ctx, ours) == nil
    assert held(ctx, other) == :kept
    assert held(ctx, nil) == :kept

    assert item(ctx, ours) == nil

    assert %{done: false, places: [%{node: "write", field: "skills"} = place], detail: detail} =
             item(ctx, other)

    assert unmarked(detail) == ~s("House style" is kept for other workflows.)
    assert unmarked(place.suggestion) =~ "Take the skill off the step"

    assert {:error, said} = publish(ctx, other)
    assert unmarked(said) =~ "Its skills may be used here"
    assert {:ok, _live} = publish(ctx, ours)
    assert audit(ctx, other) == []
  end

  test "a workflow whose live version uses it goes on, publishes again and says so", ctx do
    skill = skill!(ctx, %{})
    workflow = workflow!(ctx, ctx.project)
    assert {:ok, _live} = publish(ctx, workflow)
    assert audit(ctx, workflow) == []

    keep!(ctx, skill, %{who: :projects, project_ids: [ctx.shop.id]})
    assert item(ctx, workflow) == nil

    assert [%{level: :warning, node: "write", field: "skills"} = finding] = audit(ctx, workflow)

    assert unmarked(finding.message) ==
             ~s(It uses "House style", which is now kept for other workflows)

    refute Publishing.holds?(finding)

    at_level!(workflow, 4)
    AI.expect_call(ctx.stand_in, {:text, "Short."})
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    assert %{state: :succeeded} = Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
    assert inspect(AI.assert_asked(ctx.stand_in).body["system"]) =~ "Be short."

    workflow
    |> Ash.reload!(opts(ctx))
    |> MishkaAutomation.save_draft!(draft("Write again."), opts(ctx))

    start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx))
    assert {:ok, _live} = publish(ctx, workflow)
  end

  test "kept for only me, a colleague's save does not take it over", ctx do
    skill = skill!(ctx, %{who: :owner})
    assert skill.owner_id == ctx.admin.id
    mine = workflow!(ctx, ctx.project)
    assert held(ctx, mine) == nil and held(ctx, nil) == nil

    colleague =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    theirs =
      create_workflow!(%{project_id: ctx.project.id, draft: draft()},
        actor: colleague,
        tenant: ctx.site.id
      )

    assert held(ctx, theirs) == :kept
    assert %{done: false} = item(ctx, theirs)

    keep!(%{ctx | admin: colleague}, skill, %{who: :owner})
    assert Ash.reload!(skill, opts(ctx)).owner_id == ctx.admin.id
  end

  test "names a project of its own site, and at least one", ctx do
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    theirs = create_project!(%{name: "Theirs"}, actor: admin, tenant: other.id)

    for ids <- [[], [theirs.id]] do
      assert_raise Ash.Error.Invalid, fn ->
        skill!(ctx, %{who: :projects, project_ids: ids})
      end
    end
  end

  test "a skill that is nowhere, or never went live, holds the publish, at a coding agent too",
       ctx do
    skill!(ctx, %{})
    file = [%{path: "SKILL.md", text: "---\nname: still-a-draft\ndescription: A.\n---\nB."}]
    MishkaAutomation.create_skill!(%{title: "Still a draft", files: file}, opts(ctx))

    made = fn steps ->
      draft = %{draft() | "steps" => steps}
      workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
      start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx))
      workflow
    end

    missing = fn workflow ->
      workflow
      |> Ash.load!([:to_do], opts(ctx))
      |> Map.get(:to_do)
      |> Enum.find(&(&1.key == "skills_missing"))
    end

    fine = made.([hand(["house-style"])])
    assert missing.(fine) == nil
    assert {:ok, _live} = publish(ctx, fine)

    broken =
      made.([hand(["house-style", "gone"]), %{hand(["still-a-draft"]) | "id" => "two"}])

    assert %{rule: "skill_missing", places: [gone, draft]} = item = missing.(broken)
    assert %{node: "hand", field: "skills", suggestion: suggestion} = gone
    assert unmarked(gone.message) =~ "The skill gone is not on this site, or has no live version."
    assert draft.node == "two"
    assert suggestion =~ "Take the skill off the step"
    assert unmarked(item.detail) =~ "still-a-draft"
    assert {:error, _held} = publish(ctx, broken)
  end

  test "one that is turned off is no more picked; the Audit says runs go on without it, and the publish goes",
       ctx do
    skill = skill!(ctx, %{})
    workflow = workflow!(ctx, ctx.project)
    steps = draft()["steps"] ++ [hand(["house-style"])]
    both = %{draft() | "steps" => steps}
    assert audit(ctx, workflow, both, "skill_off") == []

    MishkaAutomation.turn_skill_off!(skill, "Out of date", opts(ctx))

    # Who may use it does not hide that it is off.
    assert held(ctx, workflow) == :off
    assert [write, hand] = audit(ctx, workflow, both, "skill_off")
    assert {write.node, hand.node} == {"write", "hand"}

    for finding <- [write, hand] do
      assert %{level: :warning, field: "skills"} = finding
      refute Publishing.holds?(finding)

      assert unmarked(finding.message) ==
               ~s(Its skill "House style" is turned off, so it works without those rules)
    end

    assert {:ok, _live} = publish(ctx, workflow)
    at_level!(workflow, 4)
    AI.expect_call(ctx.stand_in, {:text, "Short."})
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    assert %{state: :succeeded} = Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
    refute inspect(AI.assert_asked(ctx.stand_in).body["system"]) =~ "Be short."
  end

  test "costs one query while nobody is kept out, and the workflow's when somebody is", ctx do
    skill = skill!(ctx, %{})
    workflow = workflow!(ctx, ctx.project)
    steps = draft()["steps"]
    shut = fn steps -> Access.shut(steps, workflow.id, ctx.site.id, nil) end

    assert {[], []} = Case.queries(fn -> shut.([%{"id" => "a", "settings" => %{}}]) end)
    assert {[], [_one]} = Case.queries(fn -> shut.(steps) end)

    keep!(ctx, skill, %{who: :projects, project_ids: [ctx.shop.id]})
    assert {[%{live?: false, step: "write"}], asked} = Case.queries(fn -> shut.(steps) end)
    assert [_skills, _workflow, _live_version] = asked
  end

  test "is chosen in the skill's form and said on its page, by a site admin and a master", ctx do
    skill!(ctx, %{})

    form = "#skill-version-1-form"

    for {conn, site_id} <- [{ctx.conn, nil}, {ctx.master_conn, ctx.site.id}] do
      {:ok, view, _html} = live(conn, Routes.skill_path("house-style", nil, site_id))
      render_async(view)
      view |> element("[data-testid=skill-write]") |> render_click()
      refute has_element?(view, form, "These projects")
      view |> form(form) |> render_change(%{"form" => %{"who" => "projects"}})
      assert has_element?(view, form, "These projects")

      view |> form(form) |> render_change(%{"form" => %{"who" => "owner"}})
      view |> form(form) |> render_submit(%{"form" => %{"note" => "Only mine"}})
      render_async(view)

      {:ok, view, _html} = live(conn, Routes.skill_path("house-style", nil, site_id))
      render_async(view)

      assert view |> element("[data-testid=skill-kept]") |> render() |> unmarked() =~
               "Workflows "
    end
  end
end
