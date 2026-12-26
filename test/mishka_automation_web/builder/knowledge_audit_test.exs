# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.KnowledgeAuditTest do
  @moduledoc """
  Knowledge's findings in the workflow editor's Audit, on `builder:audit:checks`: a Keep a note
  step that names a memory the person may not keep notes in (a linked system's, which keeps
  none) is an error pinned on its "Keep it in", and one that keeps notes where the workflow's
  searches never read is a warning, as is a step that adds notes before it asks with no memory the
  person may read (#314).
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge, only: [linked_memory!: 3]

  require Ash.Query

  alias MishkaAutomation.{Knowledge, KnowledgeMemory}
  alias MishkaAutomationWeb.Builder.{Document, KnowledgeAudit, WorkflowKind}
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsCore.Builder.Events

  @search %{
    "id" => "find",
    "group" => "g",
    "type" => "knowledge.search",
    "name" => "Find",
    "settings" => %{"query" => "refunds"}
  }

  @waits "knowledge_waits"

  setup :automation_site

  setup ctx do
    {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)
    plug_in(Knowledge.Source.event(), MishkaAutomation.Test.KnowledgeShelf.Sources)

    project =
      KnowledgeMemory
      |> Ash.Query.filter(origin == :project and project_id == ^ctx.project.id)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    {:ok, site} = Knowledge.site_memory(ctx.site.id)

    workflow =
      published_workflow!(%{project_id: ctx.project.id, draft: draft([@search])}, opts(ctx))

    %{project_memory: project, site_memory: site, workflow: workflow}
  end

  defp draft(steps, knowledge \\ nil),
    do:
      %{
        "meta" => %{"name" => "Answers #{System.unique_integer([:positive])}"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g", "x" => 40, "y" => 40}],
        "steps" => steps
      }
      |> then(&if(knowledge, do: Map.put(&1, "knowledge", knowledge), else: &1))

  defp save(settings),
    do: %{
      "id" => "keep",
      "group" => "g",
      "type" => "knowledge.save",
      "name" => "Keep",
      "settings" => Map.merge(%{"title" => "A note", "text" => "Its text."}, settings)
    }

  # The tip that a note waits is a test of its own.
  defp found(draft, ctx), do: draft |> all_found(ctx) |> Enum.reject(&(&1.rule == @waits))

  defp all_found(draft, ctx) do
    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()

    graph
    |> Graph.dump()
    |> KnowledgeAudit.findings(%{actor: ctx.admin, site_id: ctx.site.id, id: ctx.workflow.id})
  end

  test "a Keep a note step in a linked memory is an error on its Keep it in, through the registry",
       ctx do
    docs = linked_memory!(ctx.site, "test.shelf", actor: ctx.admin, name: "Docs check")
    draft = draft([save(%{"memory_id" => docs.id})])

    assert [%{rule: "knowledge_write", level: :error, node: "keep", field: "memory_id"} = finding] =
             found(draft, ctx)

    assert [%{rule: "knowledge_write"}] =
             found(
               draft([@search, save(%{"memory_id" => docs.id})], %{
                 "reads" => [ctx.site_memory.id]
               }),
               ctx
             ),
           "a memory that takes no notes is not also said to be unread"

    assert finding.message =~ "Docs check"
    assert finding.detail =~ "keeps no notes"

    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()

    checks =
      Events.audit_checks([], %{
        editor: WorkflowKind.key(),
        document: Graph.dump(graph),
        ctx: %{actor: ctx.admin, site_id: ctx.site.id, id: ctx.workflow.id}
      })

    assert Enum.any?(checks, &(&1.rule == "knowledge_write" and &1.node == "keep"))
  end

  test "a step that adds notes with no memory the person may read is a warning, one read", ctx do
    asks =
      &%{
        "id" => "ask",
        "group" => "g",
        "type" => "ai.generate",
        "name" => "Ask",
        "settings" => %{"prompt" => "Write it", "notes" => &1}
      }

    assert found(draft([asks.(%{"on" => true})]), ctx) == []
    gone = Ash.UUID.generate()
    nowhere = draft([asks.(%{"on" => true, "memory_ids" => [gone]})])

    assert [%{rule: "knowledge_notes", level: :warning, node: "ask"}] = found(nowhere, ctx)
    assert {_found, [_memories]} = queries(fn -> found(nowhere, ctx) end)
    assert {[], []} = queries(fn -> found(draft([asks.(%{"on" => false})]), ctx) end)

    away = create_site!()
    {:ok, _made} = Knowledge.ensure_memories(away.id)

    person =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    {:ok, graph} = [asks.(%{"on" => true})] |> draft() |> Document.to_graph() |> Graph.builder()

    assert [%{rule: "knowledge_notes"}] =
             graph
             |> Graph.dump()
             |> KnowledgeAudit.findings(%{actor: person, site_id: away.id, id: nil}),
           "a person of another site may read none of its memories"
  end

  test "the workflow's Knowledge it writes in a linked memory is an error too", ctx do
    docs = linked_memory!(ctx.site, "test.shelf", actor: ctx.admin, name: "Docs check")

    assert [%{rule: "knowledge_write"} = finding] =
             found(draft([], %{"reads" => [], "writes" => docs.id}), ctx)

    refute Map.has_key?(finding, :node)
  end

  test "a note kept where the workflow's searches never read is a warning; reading it clears it",
       ctx do
    unread = draft([@search, save(%{})], %{"reads" => [ctx.site_memory.id], "writes" => nil})

    assert [%{rule: "knowledge_unread", level: :warning, node: "keep"} = finding] =
             found(unread, ctx)

    assert finding.message =~ ctx.project_memory.name

    read =
      draft([@search, save(%{})], %{
        "reads" => [ctx.site_memory.id, ctx.project_memory.id],
        "writes" => nil
      })

    assert found(read, ctx) == []
    assert found(draft([@search, save(%{})]), ctx) == [], "no reads named: it reads every memory"
  end

  describe "a note that waits for a person" do
    defp tips(draft, ctx), do: draft |> all_found(ctx) |> Enum.filter(&(&1.rule == @waits))

    defp at_once!(memory, ctx),
      do:
        memory
        |> Ash.Changeset.for_update(:update, %{bot_notes_wait: false}, opts(ctx))
        |> Ash.update!()

    test "is said beforehand on Keep it in, with where to turn it off, and holds no publish",
         ctx do
      assert [%{level: :note, node: "keep", field: "memory_id"} = tip] =
               tips(draft([save(%{})]), ctx)

      assert unmarked(tip.message) =~ "What it keeps in #{ctx.project_memory.name} waits"
      assert unmarked(tip.suggestion) =~ "A note from a bot waits for a person"
      refute MishkaAutomation.Builder.Publishing.holds?(tip)

      at_once!(ctx.project_memory, ctx)
      assert tips(draft([save(%{})]), ctx) == []
    end

    test "is about the memory the step writes: its own, the workflow's, or the site's for the site",
         ctx do
      at_once!(ctx.project_memory, ctx)

      for draft <- [
            draft([save(%{"scope" => "site"})]),
            draft([save(%{"memory_id" => ctx.site_memory.id})]),
            draft([save(%{})], %{"reads" => [], "writes" => ctx.site_memory.id})
          ] do
        assert [%{message: message}] = tips(draft, ctx)
        assert message =~ ctx.site_memory.name
      end
    end

    test "is said of a step that keeps its answer too, with two reads for the draft", ctx do
      asks = %{
        "id" => "ask",
        "group" => "g",
        "type" => "ai.generate",
        "name" => "Ask",
        "settings" => %{"prompt" => "Write it", "keep" => %{"on" => true}}
      }

      assert {[%{node: "ask"}], [_writable, _memories]} =
               queries(fn -> tips(draft([asks]), ctx) end)

      assert {[_unread, _tip], [_may, _named]} =
               queries(fn ->
                 all_found(
                   draft([@search, save(%{})], %{"reads" => [ctx.site_memory.id]}),
                   ctx
                 )
               end)
    end
  end

  test "a draft opened in the builder keeps what it reads and writes", ctx do
    knowledge = %{"reads" => [ctx.site_memory.id], "writes" => ctx.project_memory.id}
    {:ok, graph} = [@search] |> draft(knowledge) |> Document.to_graph() |> Graph.builder()

    assert MishkaAutomation.Builder.WorkflowKnowledge.of(graph) == knowledge
    assert graph |> Graph.dump() |> Document.to_draft() |> Map.get("knowledge") == knowledge
  end

  test "a draft with no Knowledge step reads nothing", ctx do
    assert found(draft([]), ctx) == []
  end
end
