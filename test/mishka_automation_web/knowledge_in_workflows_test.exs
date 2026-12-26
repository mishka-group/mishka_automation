# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.KnowledgeInWorkflowsTest do
  @moduledoc """
  Knowledge in workflows on the pages (#241): the builder's Workflow tab names the memories its
  Knowledge steps read and write, a Knowledge step's Setup shows "Knowledge it reads" and
  "Knowledge it writes", One workflow's "Knowledge it reads" opens Knowledge filtered to each
  memory, a run's "What it read" opens the note it read, and the Control room counts the notes
  runs read today.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Knowledge,
    only: [memory!: 2, note!: 2, index!: 1, share_request: 1, decide_share: 3, reader: 2]

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Knowledge
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Run.KeptNote
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @search %{
    "id" => "find",
    "group" => "main",
    "type" => "knowledge.search",
    "name" => "Find",
    "settings" => %{"query" => "refunds"}
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Support"}, actor: admin, tenant: site.id)
    {:ok, _made} = Knowledge.ensure_memories(site.id)
    desk = memory!(site, name: "Desk notes", actor: admin)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{admin: admin, project: project, desk: desk, opts: [actor: admin, tenant: site.id]}
  end

  defp draft(steps, extra \\ %{}),
    do:
      Map.merge(
        %{
          "meta" => %{"name" => "Answers"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "main", "name" => "Main"}],
          "steps" => steps
        },
        extra
      )

  defp knowledge_of(workflow) do
    EditorSessionState.tokens()
    |> Enum.map(&DocumentSession.fetch/1)
    |> Enum.find_value(fn
      {:ok, %{resource_id: id, document: document}} when id == workflow.id -> document
      _other -> nil
    end)
    |> MishkaAutomation.Builder.WorkflowKnowledge.of()
  end

  test "the builder's Workflow tab keeps the memories the workflow reads and writes, and a step shows them",
       ctx do
    workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft([@search])}, ctx.opts)
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))

    render_hook(view, "set_left_tab", %{"tab" => "inspector"})
    assert has_element?(view, "[data-testid=workflow-rail-knowledge]", "Knowledge it reads")
    assert has_element?(view, "[data-testid=workflow-rail-knowledge]", "Knowledge it writes")

    view
    |> element("[id^=multi-select-workflow-knowledge-draft][id$=-reads]")
    |> render_hook("relation_toggle", %{
      "filter" => "reads",
      "id" => ctx.desk.id,
      "label" => "Desk notes"
    })

    assert knowledge_of(workflow) == %{"reads" => [ctx.desk.id], "writes" => nil}

    view
    |> element("[id^=search-select-workflow-knowledge-draft][id$=-writes]")
    |> render_hook("relation_select", %{
      "filter" => "writes",
      "id" => ctx.desk.id,
      "label" => "Desk notes"
    })

    assert knowledge_of(workflow) == %{"reads" => [ctx.desk.id], "writes" => ctx.desk.id}

    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "find"))
    assert has_element?(view, "[data-testid=step-knowledge-reads]", "Desk notes")
    assert has_element?(view, "[data-testid=step-knowledge-writes]", "Nothing")
  end

  test "a Keep a note step says where it writes: its own pick, else the workflow's, else the project's",
       ctx do
    save = %{
      "id" => "keep",
      "group" => "main",
      "type" => "knowledge.save",
      "name" => "Keep",
      "settings" => %{"title" => "Asked", "text" => "A question."}
    }

    workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft([save])}, ctx.opts)
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "keep"))

    assert has_element?(view, "[data-testid=step-knowledge-writes]", "Its project's memory")
    assert has_element?(view, "#step-setup-keep-form", "Keep it in")
  end

  test "One workflow's Knowledge it reads names each memory and opens Knowledge filtered to it",
       ctx do
    named = draft([@search], %{"knowledge" => %{"reads" => [ctx.desk.id]}})

    workflow =
      %{project_id: ctx.project.id, draft: named}
      |> create_workflow!(ctx.opts)
      |> MishkaAutomation.publish_workflow!(ctx.opts)

    {:ok, view, _html} = live(ctx.conn, Routes.workflow_path(workflow.id))
    render_async(view)

    assert has_element?(
             view,
             ~s([data-testid=uses-knowledge] [data-testid=uses-chip][href="#{Routes.knowledge_path(mem: ctx.desk.id)}"]),
             "Desk notes"
           )

    every =
      %{project_id: ctx.project.id, draft: draft([@search])}
      |> create_workflow!(ctx.opts)
      |> MishkaAutomation.publish_workflow!(ctx.opts)

    {:ok, view, _html} = live(ctx.conn, Routes.workflow_path(every.id))
    render_async(view)

    chips =
      view
      |> element("[data-testid=uses-knowledge]")
      |> render()

    assert chips =~ "Desk notes"
    assert chips =~ "Site memory"
  end

  test "a run's What it read opens the note it read, and the Control room counts it", ctx do
    {:ok, site_memory} = Knowledge.site_memory(ctx.site.id)

    note =
      note!(site_memory,
        title: "Refund policy",
        text: "Refunds take fourteen days.",
        actor: ctx.admin
      )

    index!(ctx.site)

    workflow =
      %{project_id: ctx.project.id, draft: draft([@search])}
      |> create_workflow!(ctx.opts)
      |> MishkaAutomation.publish_workflow!(ctx.opts)

    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    {:ok, view, _html} = live(ctx.conn, Routes.run_path(run.id))

    assert has_element?(
             view,
             ~s([data-testid=run-fact-link-read][href="#{Routes.knowledge_note_path(note.id, "runs")}"]),
             "What it read"
           )

    {:ok, control, _html} = live(log_in(build_conn_for_host(), ctx.admin), Routes.control_path())
    render_async(control)
    assert render(control) =~ "Read by runs today"
  end

  describe "the note a run's step kept" do
    setup ctx do
      keep = %{
        "id" => "keep",
        "group" => "main",
        "type" => "knowledge.save",
        "name" => "Keep",
        "settings" => %{"title" => "Asked", "text" => "Refunds take fourteen days."}
      }

      workflow =
        %{project_id: ctx.project.id, draft: draft([keep])}
        |> create_workflow!(ctx.opts)
        |> MishkaAutomation.publish_workflow!(ctx.opts)

      run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
      drain()

      note =
        Ash.read_one!(MishkaAutomation.KnowledgeNote, tenant: ctx.site.id, authorize?: false)

      %{run: run, note: note, request: share_request(note)}
    end

    defp kept_note(view), do: element(view, "[data-testid=run-kept-note]")

    defp opens?(view, path),
      do: has_element?(view, ~s([data-testid=run-kept-note-open][href="#{path}"]))

    test "waits, says the run, with its card; once it is shared the open page says that", ctx do
      {:ok, view, _html} = live(ctx.conn, Routes.run_path(ctx.run.id))

      assert view |> kept_note() |> render() =~
               "waits for a person, so search does not find it yet"

      assert opens?(view, Routes.decisions_path(ctx.request.card_id))

      assert {:ok, _decided} = decide_share(ctx.request, "approved", ctx.admin)
      _heard = :sys.get_state(view.pid)
      assert view |> kept_note() |> render() =~ "Somebody shared this note, so search finds it."
      assert opens?(view, Routes.knowledge_note_path(ctx.note.id))
    end

    test "is read on its card in Decisions, and whole behind Show all", ctx do
      {:ok, view, _html} = live(ctx.conn, Routes.decisions_path(ctx.request.card_id))
      render_async(view)

      assert view |> element("[data-testid=card-handed-on]") |> render() =~
               "Refunds take fourteen days."

      render_click(view, "look", %{"id" => ctx.request.card_id})

      assert view |> element("[data-testid=drawer-look]") |> render() =~
               "Refunds take fourteen days."
    end

    test "opens the note for a reader who may not see its card, and the master sees the card",
         ctx do
      reader = reader(ctx.site, project: ctx.project)

      step = %{
        type: "knowledge.save",
        step_run: %{output: %{"note_id" => ctx.note.id, "waits" => true}}
      }

      note_path = Routes.knowledge_note_path(ctx.note.id)
      card_path = Routes.decisions_path(ctx.request.card_id)

      assert %{state: :needs_approval, path: ^note_path} =
               KeptNote.read(step, ctx.site.id, reader)

      master = create_user_with_permissions!(["*"], [])

      assert {%{path: ^card_path}, reads} =
               queries(fn -> KeptNote.read(step, ctx.site.id, master) end)

      assert Enum.drop(reads, 3) == []

      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      refute KeptNote.read(step, ctx.site.id, stranger)

      assert {nil, []} =
               queries(fn ->
                 KeptNote.read(%{step | type: "flow.log"}, ctx.site.id, ctx.admin)
               end)
    end
  end

  test "a run with no Knowledge step has no What it read link", ctx do
    log = %{
      "id" => "log",
      "group" => "main",
      "type" => "flow.log",
      "name" => "Log",
      "settings" => %{"message" => "hi"}
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft([log])}
      |> create_workflow!(ctx.opts)
      |> MishkaAutomation.publish_workflow!(ctx.opts)

    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    {:ok, view, _html} = live(ctx.conn, Routes.run_path(run.id))
    refute has_element?(view, "[data-testid=run-fact-link-read]")
  end
end
