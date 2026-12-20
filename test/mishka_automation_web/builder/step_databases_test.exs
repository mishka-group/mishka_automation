# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.StepDatabasesStore do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Test.KnowledgeReferenceSystem]}}
end

defmodule MishkaAutomationWeb.Builder.StepDatabasesTest do
  @moduledoc """
  One workflow reads two databases (#241, #243): a Search Knowledge step reads a memory of the
  built-in system, another a memory of a store a plugin added (the test-only reference system,
  `MishkaAutomation.Test.KnowledgeReferenceSystem`). The builder's inspector shows "Memories it
  reads" right under the step's Knowledge lines, each memory with its database, the header names
  the databases when one is not the built-in one, and the Workflow tab's pickers name them too.
  A run's step reads only its own memory, and the run's "What it read" opens both notes. As a
  master and as a site admin.
  """
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Knowledge, only: [memory!: 2, note!: 2, index!: 1]
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Knowledge
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @moduletag :capture_log

  @built_in "Desk notes · Built in (Postgres with pgvector)"
  @elsewhere "Kept elsewhere · Reference store (this node's memory)"

  setup :serve_localhost!

  setup %{site: site} do
    :ok =
      MishkaAutomation.Test.Case.plug_in(
        :memory_systems,
        MishkaAutomation.Test.Hooks.StepDatabasesStore
      )

    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    master = create_admin("step-databases-master@example.com")
    AdminSite.keep(master, site.id)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Support"}, actor: admin, tenant: site.id)
    {:ok, _made} = Knowledge.ensure_memories(site.id)
    desk = memory!(site, name: "Desk notes", actor: admin)
    elsewhere = memory!(site, name: "Kept elsewhere", system: "test.reference", actor: admin)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    steps = [
      search("find_desk", "Find at the desk", desk.id),
      search("find_elsewhere", "Find elsewhere", elsewhere.id)
    ]

    workflow =
      create_workflow!(
        %{project_id: project.id, draft: draft(steps)},
        actor: admin,
        tenant: site.id
      )

    %{
      admin: admin,
      master_conn: log_in(build_conn_for_host(), master),
      admin_conn: log_in(build_conn_for_host(), admin),
      project: project,
      desk: desk,
      elsewhere: elsewhere,
      workflow: workflow,
      opts: [actor: admin, tenant: site.id]
    }
  end

  defp search(id, name, memory_id),
    do: %{
      "id" => id,
      "group" => "main",
      "type" => "knowledge.search",
      "name" => name,
      "settings" => %{"query" => "refunds", "memory_ids" => [memory_id]}
    }

  defp draft(steps),
    do: %{
      "meta" => %{"name" => "Answers"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "mode" => "in_order"}],
      "steps" => steps
    }

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(
      &(&1
        |> LazyHTML.text()
        |> String.replace(["\u2068", "\u2069"], "")
        |> String.split()
        |> Enum.join(" "))
    )
  end

  test "each step's inspector shows its memory with its database, the picker first", ctx do
    for conn <- [ctx.master_conn, ctx.admin_conn] do
      {:ok, view, _html} = live(conn, Routes.builder_path(ctx.workflow.id, step: "find_desk"))

      assert text(view, "[data-testid=step-knowledge-reads]") == [@built_in]
      refute has_element?(view, "[data-testid=step-rail-databases]")
      assert [line] = text(view, "[data-testid=step-knowledge-databases]")
      assert line =~ "different databases"
      assert line =~ "merges the hits"

      setup = view |> element("[data-testid=step-setup]") |> render()
      {picker, _} = :binary.match(setup, "Memories it reads")
      {value_pick, _} = :binary.match(setup, "+ Value from a step")
      assert picker < value_pick

      {:ok, view, _html} =
        live(conn, Routes.builder_path(ctx.workflow.id, step: "find_elsewhere"))

      assert text(view, "[data-testid=step-knowledge-reads]") == [@elsewhere]

      assert text(view, "[data-testid=step-rail-databases]") == [
               "Reads from Reference store (this node's memory)"
             ]
    end
  end

  test "the Workflow tab's Knowledge it reads names each memory's database", ctx do
    for conn <- [ctx.master_conn, ctx.admin_conn] do
      {:ok, view, _html} = live(conn, Routes.builder_path(ctx.workflow.id))
      render_hook(view, "set_left_tab", %{"tab" => "inspector"})

      view
      |> element("[id^=multi-select-workflow-knowledge-draft][id$=-reads]")
      |> render_hook("relation_focus", %{"filter" => "reads"})

      offered =
        text(view, "[data-testid=workflow-rail-knowledge] [data-role=gervaz-relation-list]")

      assert Enum.any?(offered, &(&1 =~ "Kept elsewhere · Reference store (this node's memory)"))
      assert Enum.any?(offered, &(&1 =~ "Desk notes · Built in (Postgres with pgvector)"))
    end
  end

  test "a run's steps each read only their own memory, and What it read opens both notes",
       ctx do
    desk_note =
      note!(ctx.desk,
        title: "Refund policy",
        text: "Refunds take fourteen days.",
        actor: ctx.admin
      )

    elsewhere_note =
      note!(ctx.elsewhere,
        title: "Refund desk",
        text: "Refunds are asked at the front desk.",
        actor: ctx.admin
      )

    index!(ctx.site)

    workflow = MishkaAutomation.publish_workflow!(ctx.workflow, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    read =
      MishkaAutomation.KnowledgeRead
      |> Ash.Query.filter(run_id == ^run.id and not is_nil(note_id))
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)
      |> Enum.group_by(& &1.step_id, & &1.note_id)
      |> Map.new(fn {step, notes} -> {step, Enum.uniq(notes)} end)

    assert read == %{"find_desk" => [desk_note.id], "find_elsewhere" => [elsewhere_note.id]}

    for conn <- [ctx.master_conn, ctx.admin_conn] do
      {:ok, view, _html} = live(conn, Routes.run_path(run.id))

      assert has_element?(
               view,
               ~s([data-testid=run-fact-link-read][href="#{Routes.knowledge_path(run: run.id)}#notes"]),
               "What it read"
             )

      {:ok, view, _html} = live(conn, Routes.knowledge_path(run: run.id))
      render_async(view)
      render_async(view)

      assert Enum.sort(text(view, "[data-testid=knowledge-note-title]")) == [
               "Refund desk",
               "Refund policy"
             ]
    end
  end
end
