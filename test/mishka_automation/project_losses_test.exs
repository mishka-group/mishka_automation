# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ProjectLossesTest do
  @moduledoc """
  What a deleted project takes with it is counted and said first (`MishkaAutomation.Project.Losses`),
  and its delete is refused, by a site's admin and by a master, while a coding task of it is at work
  or waits for a person. The cards of the share requests that go with it are closed, not left waiting.
  """

  # The hub counts its calls on a table of the node.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase, module: MishkaAutomation.Hooks.CodingTools

  import MishkaAutomation.Dev.Generator, only: [budget: 1, coding_task: 1, generate: 1]
  import MishkaAutomation.Test.StandInAgent, only: [agent!: 1, call!: 3]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.{CodingTask, KnowledgeNote, KnowledgeShareRequest, Project, Wait}
  alias MishkaAutomation.Engine.Journal
  alias MishkaAutomation.Project.Losses
  alias MishkaAutomation.Test.Knowledge

  setup do
    people = people!(["admin:dashboard:automation:*"])
    project = create_project!([name: "Shop"], actor: people.admin, tenant: people.site.id)

    next =
      create_project!([name: "Next door"], actor: people.stranger, tenant: people.other.id)

    Map.merge(people, %{project: project, next: next})
  end

  defp task!(ctx, opts \\ []) do
    [project_id: ctx.project.id]
    |> Keyword.merge(opts(ctx))
    |> Keyword.merge(opts)
    |> coding_task()
    |> generate()
  end

  defp budget!(ctx, project),
    do:
      [scope: :project, scope_id: project.id]
      |> Keyword.merge(opts(ctx))
      |> budget()
      |> generate()

  defp claimed!(ctx, opts) do
    task = task!(ctx, opts)
    call!(ctx.agent, "tasks.claim", %{"task_id" => task.id})
    task
  end

  defp said(project) do
    {:ok, losses} = Losses.of(project)
    said = Losses.said(losses)
    said && unmarked(said)
  end

  # The two ways to delete a project or a memory: a site's admin on their own site, and a master on
  # All sites, whose record carries no site.
  defp deletes(ctx) do
    [
      &destroy(&1, :destroy, opts(ctx)),
      &(&1
        |> Ash.Resource.put_metadata(:tenant, nil)
        |> destroy(:master_destroy, actor: ctx.master))
    ]
  end

  defp destroy(record, action, by),
    do: record |> Ash.Changeset.for_destroy(action, %{}, by) |> Ash.destroy()

  defp sentence({:error, %Ash.Error.Invalid{errors: [%{field: :id, message: message}]}}),
    do: unmarked(message)

  # A note about `project`, kept in a memory of the site.
  defp about!(ctx, memory, project),
    do: Knowledge.note!(memory, scope: :project, project_id: project.id, actor: ctx.admin)

  defp asked!(ctx, note) do
    KnowledgeShareRequest
    |> Ash.Changeset.for_create(
      :ask,
      %{note_id: note.id, to_scope: :site, why: "Everyone asks"},
      opts(ctx)
    )
    |> Ash.create!()
  end

  defp card(ctx, request),
    do: Ash.get!(Wait, request.card_id, tenant: ctx.site.id, authorize?: false)

  defp there?(%resource{id: id}, site),
    do: match?({:ok, %{}}, Ash.get(resource, id, tenant: site.id, authorize?: false))

  describe "what goes with it" do
    test "every reference that goes with a project is one its losses count" do
      counted = [
        MishkaAutomation.CodingTask,
        MishkaAutomation.KnowledgeMemory,
        MishkaAutomation.KnowledgeNote,
        MishkaAutomation.RunEvent,
        MishkaAutomation.SavedTemplate
      ]

      # Its people, whom the window names, the search index of its notes, and what the lesson writer made of each
      # repair: the lessons that came of it are counted as notes.
      named_else = [
        MishkaAutomation.KnowledgeItem,
        MishkaAutomation.KnowledgePiece,
        MishkaAutomation.LessonReview,
        MishkaAutomation.ProjectMember
      ]

      going =
        for resource <- Ash.Domain.Info.resources(MishkaAutomation),
            %{destination: Project, name: name} <- Ash.Resource.Info.relationships(resource),
            %{on_delete: :delete} <- [AshPostgres.DataLayer.Info.reference(resource, name)],
            do: resource

      assert going |> Enum.uniq() |> Enum.sort() == Enum.sort(counted ++ named_else)
    end

    test "a project with only its people loses nothing more", ctx do
      assert Losses.of(ctx.project) == {:ok, []}
      assert Losses.said([]) == nil
    end

    test "only what there is is counted, on its own site alone", ctx do
      task!(ctx)

      [project_id: ctx.next.id, actor: ctx.stranger, tenant: ctx.other.id]
      |> coding_task()
      |> generate()

      made = [kind: :project, project_id: ctx.project.id, name: "Suppliers"]
      memory = Knowledge.memory!(ctx.site, made ++ [actor: ctx.admin])
      Knowledge.source!(memory, ctx.admin)
      shared = Knowledge.memory!(ctx.site, actor: ctx.admin)

      Knowledge.note!(memory, actor: ctx.admin)

      about = about!(ctx, shared, ctx.project)

      Knowledge.note!(shared, actor: ctx.admin)
      gone = Knowledge.note!(memory, actor: ctx.admin)
      MishkaAutomation.archive_note!(gone, opts(ctx))

      asked!(ctx, about)

      {:ok, _line} =
        Journal.outside(ctx.site.id, "agent_session",
          message: "It is done.",
          about: %{project_id: ctx.project.id}
        )

      assert said(ctx.project) ==
               "With it go for good: 1 coding task, 2 notes, 1 archived note, " <>
                 "1 open request to share a note, 1 memory made for it, " <>
                 "1 source that captures by itself, and 1 line of the log."

      assert said(ctx.next) == "With it go for good: 1 coding task."

      assert :ok = MishkaAutomation.destroy_project(ctx.project, opts(ctx))
      refute there?(struct(KnowledgeNote, id: about.id), ctx.site)
      assert said(ctx.next) == "With it go for good: 1 coding task."
    end

    test "its budget is counted and goes with it, by a site's admin and by a master, no other's",
         ctx do
      staying = budget!(ctx, ctx.project)

      for delete <- deletes(ctx) do
        project = create_project!([name: "Fair"], opts(ctx))
        going = budget!(ctx, project)

        assert said(project) == "With it go for good: 1 budget."
        assert :ok = delete.(project)
        refute there?(going, ctx.site)
        assert there?(staying, ctx.site)
      end
    end

    test "a publisher who may not set a budget still deletes the project with it", ctx do
      publisher =
        create_user_with_permissions!(["admin:dashboard:automation:project"],
          site_id: ctx.site.id
        )

      project = create_project!([name: "Fair"], actor: publisher, tenant: ctx.site.id)
      budget = budget!(ctx, project)

      assert :ok =
               MishkaAutomation.destroy_project(project, actor: publisher, tenant: ctx.site.id)

      refute there?(budget, ctx.site)
    end

    test "a template saved for it is counted once its workflow has moved", ctx do
      other = create_project!([name: "Other"], opts(ctx))

      workflow =
        create_workflow!([name: "Digest", project_id: ctx.project.id, draft: %{}], opts(ctx))

      for name <- ["One", "Two"],
          do:
            {:ok, _saved} =
              MishkaAutomation.save_template(%{workflow_id: workflow.id, name: name}, opts(ctx))

      MishkaAutomation.move_workflow!(workflow, other.id, opts(ctx))
      assert said(ctx.project) == "With it go for good: 2 saved templates."
    end
  end

  describe "the card of an open share request" do
    test "closes with the project, by a site's admin and by a master", ctx do
      memory = Knowledge.memory!(ctx.site, actor: ctx.admin)

      for delete <- deletes(ctx) do
        project = create_project!([name: "Fair"], opts(ctx))
        going = asked!(ctx, about!(ctx, memory, project))
        staying = asked!(ctx, about!(ctx, memory, ctx.project))

        assert :ok = delete.(project)
        assert card(ctx, going).state == :cancelled
        assert card(ctx, staying).state == :open
      end
    end

    test "closes with a memory", ctx do
      for delete <- deletes(ctx) do
        memory = Knowledge.memory!(ctx.site, actor: ctx.admin)
        request = asked!(ctx, about!(ctx, memory, ctx.project))
        assert card(ctx, request).state == :open
        assert :ok = delete.(memory)
        assert card(ctx, request).state == :cancelled
      end
    end
  end

  describe "a coding task at work" do
    setup ctx, do: agent!(ctx)

    test "holds the project for a site's admin and for a master, which is told its title", ctx do
      task = claimed!(ctx, title: "Fix the cart")

      for delete <- deletes(ctx) do
        assert sentence(delete.(ctx.project)) ==
                 ~s(A coding task of it is still at work or waits for a person: "Fix the cart". ) <>
                   "Stop it on Coding agents first, or wait until it is done."
      end

      assert there?(task, ctx.site) and there?(ctx.project, ctx.site)
    end

    test "holds it while the task waits for a person", ctx do
      task = claimed!(ctx, title: "Fix the cart")

      call!(ctx.agent, "tasks.ask", %{
        "task_id" => task.id,
        "what" => "Install a package",
        "why" => "The test needs it",
        "wait_seconds" => 0
      })

      assert %{state: :waiting} =
               Ash.get!(CodingTask, task.id, tenant: ctx.site.id, authorize?: false)

      for delete <- deletes(ctx), do: assert(sentence(delete.(ctx.project)) =~ ~s("Fix the cart"))
    end

    test "that a run waits for holds it too, three named and the others counted", ctx do
      # Neither is at work yet, but a workflow's run waits for each.
      for number <- 1..5,
          do: ctx |> task!(title: "Task #{number}") |> Ash.Seed.update!(%{kind: :step})

      assert ctx |> deletes() |> hd() |> then(&sentence(&1.(ctx.project))) =~
               ~s(5 coding tasks of it are still at work or wait for a person: "Task 1", "Task 2", "Task 3", and 2 more.)
    end

    test "its title is not told to who may not read coding tasks", ctx do
      claimed!(ctx, title: "Fix the cart")

      manager =
        create_user_with_permissions!(["admin:dashboard:automation:project"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: manager.id, role: :publisher},
        opts(ctx)
      )

      told =
        sentence(
          MishkaAutomation.destroy_project(ctx.project, actor: manager, tenant: ctx.site.id)
        )

      assert told =~ "A coding task of it is still at work or waits for a person."
      refute told =~ "Fix the cart"
    end

    test "one of another site holds nothing here, and one a person ended lets it go", ctx do
      task = claimed!(ctx, title: "Fix the cart")

      assert :ok =
               MishkaAutomation.destroy_project(ctx.next,
                 actor: ctx.stranger,
                 tenant: ctx.other.id
               )

      task
      |> then(&Ash.get!(CodingTask, &1.id, opts(ctx)))
      |> Ash.Changeset.for_update(:stop, %{why: "Not needed"}, opts(ctx))
      |> Ash.update!()

      assert :ok = ctx |> deletes() |> List.last() |> then(& &1.(ctx.project))
      refute there?(task, ctx.site)
    end
  end

  test "an agent never deletes a project, not with a person's yes either", ctx do
    task!(ctx)

    for {user, args} <- [
          {ctx.admin, %{"id" => ctx.project.id}},
          {ctx.master, %{"id" => ctx.project.id, "site" => ctx.site.id}}
        ],
        asked <- [false, true] do
      key = caller(user, ctx.site.id, group: "dev", read_only: false)

      assert {:refused, {:person, _line}} =
               MishkaAutomation.Hub.Call.run(key, "automation:project:destroy", args,
                 asked: asked
               )
    end

    assert there?(ctx.project, ctx.site)
    assert [] = Ash.read!(Wait, tenant: ctx.site.id, authorize?: false)
  end
end
