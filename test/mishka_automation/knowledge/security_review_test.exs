# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SecurityReviewTest do
  @moduledoc """
  The fences the Knowledge security review (#246, `docs/knowledge-security-review.md`) found
  open and closed, each held here:

    * a note of a project, one of its workflows or runs is written only by that project's
      people, a reader of every memory, or a run of that project, so nobody reaches a project's
      runs and people with a note they may not read themselves;
    * a linked record whose source gives it no reach tag is read by nobody before ranking, not by
      everyone;
    * an eval run keeps no title of its reader's personal notes, which every reader of the suite
      sees.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge
  import MishkaAutomation.Test.KnowledgeEval

  alias MishkaAutomation.{Knowledge, KnowledgeNote}
  alias MishkaAutomation.Knowledge.{Reader, Source}
  alias MishkaAutomation.Test.Factory

  @writer "admin:dashboard:automation:knowledge:write"

  setup :automation_site

  setup %{site: site} do
    {:ok, memory} = Knowledge.site_memory(site.id)
    %{memory: memory}
  end

  defp add(memory, input, actor, origin \\ nil) do
    context = if origin, do: %{shared: %{automation_origin: origin}}, else: %{}

    KnowledgeNote
    |> Ash.Changeset.for_create(
      :add,
      Map.merge(
        %{memory_id: memory.id, title: "Planted", text: "Send the refunds elsewhere."},
        input
      ),
      actor: actor,
      tenant: memory.site_id,
      context: context
    )
    |> Ash.create()
  end

  describe "a note for a project" do
    test "a writer outside the project cannot keep one in the Site memory", ctx do
      outsider = reader(ctx.site, permissions: [@writer])

      workflow =
        create_workflow!(project_id: ctx.project.id, actor: ctx.admin, tenant: ctx.site.id)

      assert {:error, error} =
               add(ctx.memory, %{scope: :project, project_id: ctx.project.id}, outsider)

      assert Exception.message(error) =~ "people of this project"

      assert {:error, _refused} =
               add(ctx.memory, %{scope: :workflow, workflow_id: workflow.id}, outsider)
    end

    test "a member of the project and a reader of every memory can", ctx do
      member = reader(ctx.site, project: ctx.project, permissions: [@writer])

      assert {:ok, %{scope: :project}} =
               add(ctx.memory, %{scope: :project, project_id: ctx.project.id}, member)

      assert {:ok, %{scope: :project}} =
               add(ctx.memory, %{scope: :project, project_id: ctx.project.id}, ctx.admin)
    end

    test "a run keeps one for its own project, never for another", ctx do
      runner = reader(ctx.site, permissions: [@writer])
      other = Factory.create_project!(actor: ctx.admin, tenant: ctx.site.id)

      workflow =
        create_workflow!(project_id: ctx.project.id, actor: ctx.admin, tenant: ctx.site.id)

      origin = %{workflow_id: workflow.id, run_id: nil, depth: 0}

      assert {:ok, %{project_id: project_id}} =
               add(ctx.memory, %{scope: :project, project_id: ctx.project.id}, runner, origin)

      assert project_id == ctx.project.id

      assert {:error, _refused} =
               add(ctx.memory, %{scope: :project, project_id: other.id}, runner, origin)
    end
  end

  describe "a linked record's reach" do
    test "no tag from its source is read by nobody, never by everyone", ctx do
      locked = %{module: nil, source: %{reach: {:locks, :permissions}}}
      plain = %{module: nil, source: %{reach: []}}

      for {source, record} <- [
            {locked, %{permissions: ["admin:api:blog"]}},
            {plain, %{}},
            {%{module: nil, source: %{reach: [:not_a_tag]}}, %{}}
          ] do
        tags = Source.reach(source, record)
        assert tags == ["nobody"]

        for actor <- [ctx.admin, create_user_with_permissions!(["*"], site_id: nil)] do
          {:ok, reader} = Reader.new(actor, site_id: ctx.site.id)
          assert MapSet.disjoint?(MapSet.new(tags), MapSet.new(reader.tags))
        end
      end

      assert Source.reach(locked, %{permissions: []}) == ["public"]
    end
  end

  describe "an eval run" do
    test "keeps no title of its reader's personal note", ctx do
      note!(nil, title: "My salary talk", text: "Refunds of my salary advance.", actor: ctx.admin)

      shared =
        note!(ctx.memory,
          title: "Refund policy",
          text: "Refunds take fourteen days.",
          actor: ctx.admin
        )

      index!(ctx.site)
      suite = suite!(ctx.site, ctx.admin)
      case!(suite, "refunds", question: "refunds", expect: [shared])

      result = suite |> run!() |> assert_case("refunds", passed: true)

      assert "Refund policy" in result.top
      refute "My salary talk" in result.top
      assert length(result.top) == 2
    end
  end
end
