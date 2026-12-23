# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.KnowledgeWorkflowTest do
  @moduledoc """
  A workflow that answers from Knowledge, run by the real engine: its Search Knowledge step reads
  the project's refund note, the run keeps what it read (`MishkaAutomation.KnowledgeRead`), its
  Keep a note step keeps what it learned, and that note waits for a person while the memory says
  so, with a share request whose card a master answers; once approved a later run reads it. The
  note's page lists the run under Used by runs.

  The engine's jobs are drained in the test (`MishkaAutomation.Test.Engine.drain/1`), its step
  types are plugins on global events, and the note page serves `localhost`, so this module runs on
  its own (`MishkaAutomation.Test.KnowledgePageCase`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, only: [index!: 1, share_request: 1, decide_share: 3]

  require Ash.Query

  alias MishkaAutomation.{KnowledgeMemory, KnowledgeNote, KnowledgeRead, Run}
  alias MishkaAutomation.StepType.KnowledgeSave
  alias MishkaAutomation.Test.KnowledgeEval
  alias MishkaAutomationWeb.Routes

  @steps [
    %{
      "id" => "find",
      "group" => "desk",
      "type" => "knowledge.search",
      "name" => "Search Knowledge",
      "settings" => %{"query" => "{{input.question}}"}
    },
    %{
      "id" => "keep",
      "group" => "desk",
      "type" => "knowledge.save",
      "name" => "Keep a note",
      "settings" => %{
        "title" => "Order {{input.order}} asked about refunds",
        "text" =>
          "The customer of order {{input.order}} asked how long a refund takes; {{steps.find.output.count}} notes answered it."
      }
    }
  ]

  setup ctx do
    person =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:automation:knowledge:write"],
        site_id: ctx.site.id
      )

    project = create_project!(%{name: "Support"}, actor: person, tenant: ctx.site.id)
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(ctx.site.id)

    [project_id: project.id, user_id: ctx.site_admin.id, role: :publisher]
    |> Keyword.merge(actor: person, tenant: ctx.site.id)
    |> MishkaAutomation.Dev.Generator.project_member()
    |> MishkaAutomation.Dev.Generator.generate()

    memory =
      KnowledgeMemory
      |> Ash.Query.filter(project_id == ^project.id)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    assert memory.bot_notes_wait, "a project's memory has a person approve a workflow's notes"

    policy =
      note!(ctx,
        memory: memory,
        title: "Refund policy",
        text: "A refund is paid within fourteen days of the request.",
        scope: :project,
        project_id: project.id,
        actor: person
      )

    index!(ctx.site)

    workflow =
      published_workflow!(
        %{
          project_id: project.id,
          draft: %{
            "meta" => %{"name" => "Refund desk"},
            "triggers" => [%{"type" => "manual"}],
            "groups" => [%{"key" => "desk", "name" => "Desk"}],
            "steps" => @steps
          }
        },
        actor: person,
        tenant: ctx.site.id
      )

    %{person: person, project: project, memory: memory, policy: policy, workflow: workflow}
  end

  defp run!(ctx, input) do
    run = start_run!(%{workflow_id: ctx.workflow.id, input: input}, opts(ctx, ctx.person))
    drain()
    Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
  end

  defp kept(ctx, title) do
    KnowledgeNote
    |> Ash.Query.filter(title == ^title)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp text(note) do
    MishkaAutomation.KnowledgeNoteVersion
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.read_one!(tenant: note.site_id, authorize?: false)
    |> Map.fetch!(:text)
  end

  defp reads(run) do
    KnowledgeRead
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read!(tenant: run.site_id, authorize?: false)
  end

  defp titles(run), do: Enum.map(run.data["steps"]["find"]["output"]["hits"], & &1["title"])

  test "a run reads the note, keeps what it read, and its own note waits for a person until a master approves it",
       ctx do
    saved = watch_telemetry([KnowledgeSave.saved_event()])
    question = "how long does a refund take"

    first = run!(ctx, %{"order" => 42, "question" => question})
    assert first.state == :succeeded
    assert %{"outcome" => "found", "output" => %{"count" => count}} = first.data["steps"]["find"]
    assert count >= 1
    assert titles(first) == ["Refund policy"]
    assert first.data["steps"]["keep"]["outcome"] == "saved"

    policy_id = ctx.policy.id

    assert [%{note_id: ^policy_id, step_id: "find", outcome: :read, by_id: by_id}] =
             reads(first)

    assert by_id == ctx.person.id

    asked = kept(ctx, "Order 42 asked about refunds")

    assert %{state: :needs_approval, added_through: :workflow, scope: :workflow} = asked
    assert asked.memory_id == ctx.memory.id and asked.workflow_id == ctx.workflow.id
    assert text(asked) =~ "order 42 asked how long a refund takes; 1 notes answered it"

    first_id = first.id

    assert_received {_saved, ^saved, %{count: 1},
                     %{run_id: ^first_id, step_id: "keep", state: :needs_approval}}

    request = share_request(asked)
    assert %{origin: :held, to_scope: :workflow, state: :open} = request
    assert request.card_id

    index!(ctx.site)
    second = run!(ctx, %{"order" => 43, "question" => question})
    refute "Order 42 asked about refunds" in titles(second), "a held note is read by no run"

    assert {:ok, %{state: :approved}} = decide_share(request, "approved", ctx.master)
    assert %{state: :fresh} = kept(ctx, "Order 42 asked about refunds")
    index!(ctx.site)

    third = run!(ctx, %{"order" => 44, "question" => question})
    assert "Order 42 asked about refunds" in titles(third)
    assert "Refund policy" in titles(third)
  end

  test "the note a run kept makes the eval suite run once it is approved, and its question passes",
       ctx do
    suite = KnowledgeEval.suite!(ctx.site, ctx.person, after_changes: 1)

    KnowledgeEval.case!(suite, "what the desk learned",
      question: "order 42 asked how long a refund takes",
      expect: [%{title: "Order 42 asked about refunds"}]
    )

    assert %{passing: 0, passed: false} = KnowledgeEval.run!(suite)
    run!(ctx, %{"order" => 42, "question" => "how long does a refund take"})
    request = share_request(kept(ctx, "Order 42 asked about refunds"))
    assert {:ok, %{state: :approved}} = decide_share(request, "approved", ctx.master)
    index!(ctx.site)
    KnowledgeEval.drain!()

    assert %{why: "changes", state: :done, passing: 1, better: 1, passed: true} =
             run = KnowledgeEval.last_run(suite)

    KnowledgeEval.assert_case(run, "what the desk learned", rank: 1, change: :fixed)
  end

  test "the read note's Used by runs lists the run to its person and a master, and to no other member",
       ctx do
    run = run!(ctx, %{"order" => 7, "question" => "refund fourteen days"})
    assert run.state == :succeeded
    person_conn = log_in(build_conn_for_host(), ctx.person)

    for conn <- [ctx.master_conn, person_conn] do
      {:ok, view, _html} = open_knowledge(conn, :note, ctx.policy, tab: "runs")
      render_async(view)

      assert has_element?(
               view,
               ~s([data-testid=knowledge-note-read][data-outcome=read][href^="#{Routes.run_path(run.id)}"]),
               "Refund desk"
             )

      assert has_element?(view, "[data-testid=knowledge-note-number-read_in]", "1 run")
    end

    {:ok, view, _html} = open_knowledge(ctx.site_admin_conn, :note, ctx.policy, tab: "runs")
    render_async(view)
    assert has_element?(view, "[data-testid=knowledge-note-reads-empty]")
  end
end
