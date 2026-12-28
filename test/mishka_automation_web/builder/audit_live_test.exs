# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.AuditLiveTest do
  @moduledoc """
  The Audit follows the workflow's runs while the builder is open: a sandbox run that starts clears
  "Never tried in the sandbox" without a reload, "Run it in memory" clears that a durable
  workflow cannot answer, and "Connect it" that a connection is missing.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Test.AnswerDesk
  alias MishkaAutomationWeb.Builder.TriggerPart
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 60}
      }
    ]
  }

  setup :serve_localhost!
  setup :set_req_test_to_shared

  setup %{site: site} do
    admin = create_admin("automation@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Walk", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{workflow: workflow, admin: admin}
  end

  test "a sandbox run that starts clears Never tried in the sandbox, with no reload",
       %{conn: conn, workflow: workflow, admin: admin, site: site} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    render_hook(view, "set_rail_tab", %{"tab" => "audit"})
    assert audit_read(view) =~ "Never tried in the sandbox"

    run = start_run!(%{workflow_id: workflow.id, sandbox: true}, actor: admin, tenant: site.id)

    send(view.pid, %Phoenix.Socket.Broadcast{event: "created", payload: %{data: run}})

    refute audit_read(view) =~ "Never tried in the sandbox"
  end

  test "one finished run is said as one, two as its last 2", %{conn: conn} = ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    check = %{
      "id" => "check",
      "group" => "main",
      "type" => "condition",
      "name" => "Check",
      "settings" => %{"rules" => [%{"path" => "input.topic", "op" => "eq", "value" => "x"}]}
    }

    workflow =
      published_workflow!(
        %{
          name: "Checked",
          project_id: ctx.workflow.project_id,
          draft: %{@draft | "steps" => [check]}
        },
        opts
      )

    for expected <- ["Of its 1 finished run outside", "Of its last 2 finished runs outside"] do
      start_run!(%{workflow_id: workflow.id, input: %{}}, opts)
      drain()
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      render_hook(view, "set_rail_tab", %{"tab" => "audit"})
      assert view |> audit_read() |> unmarked() =~ expected
    end
  end

  describe "Run it in memory" do
    setup ctx do
      AnswerDesk.memory!(ctx.site.id)
      yes = AnswerDesk.step("yes", "flow.answer", %{"values" => %{"allow" => "yes"}})
      draft = AnswerDesk.draft("cms_core:page:before_create", %{}, [yes], [])

      %{
        gate:
          create_workflow!(
            %{
              name: "Gate",
              project_id: ctx.workflow.project_id,
              draft: Map.delete(draft, "limits")
            },
            actor: ctx.admin,
            tenant: ctx.site.id
          )
      }
    end

    test "asks first, sets how the workflow runs, and Undo in its window puts it back", ctx do
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.gate.id))
      render_hook(view, "set_rail_tab", %{"tab" => "audit"})
      assert audit_read(view) =~ "A durable workflow cannot answer"

      open_window(view, ctx)
      assert has_element?(view, "[data-testid=builder-run-in-memory][data-mode=durable]")
      assert mode(ctx) == :durable

      view
      |> element("[data-testid=builder-run-in-memory] [data-testid=builder-window-save]")
      |> render_click()

      assert has_element?(view, "[data-testid=builder-run-in-memory][data-mode=memory]")
      assert mode(ctx) == :memory
      refute audit_read(view) =~ "A durable workflow cannot answer"

      view |> element("[data-testid=builder-run-in-memory-undo]") |> render_click()
      assert has_element?(view, "[data-testid=builder-run-in-memory][data-mode=durable]")
      assert mode(ctx) == :durable
      assert audit_read(view) =~ "A durable workflow cannot answer"

      assert ["Runs durable", "Runs in memory" | _older] = history(ctx.gate.id)
    end

    test "says why when memory runs were turned off meanwhile, and changes nothing", ctx do
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.gate.id))
      open_window(view, ctx)
      {:ok, _off} = MishkaCmsCore.Settings.put(MishkaAutomation.Memory.sites_key(), [])

      view
      |> element("[data-testid=builder-run-in-memory] [data-testid=builder-window-save]")
      |> render_click()

      assert has_element?(
               view,
               "[data-testid=builder-run-in-memory-refused]",
               "Memory runs are off for this site"
             )

      assert mode(ctx) == :durable
    end
  end

  describe "Connect it" do
    setup ctx do
      steps =
        for {id, name} <- [{"ask", "Help desk"}, {"read", "Orders"}, {"again", "help desk"}] do
          settings = %{"url" => "/tickets", "connection" => name}

          %{
            "id" => id,
            "group" => "main",
            "type" => "http",
            "name" => "Call " <> id,
            "settings" => settings
          }
        end

      workflow =
        create_workflow!(
          %{
            name: "Desk",
            project_id: ctx.workflow.project_id,
            draft: %{@draft | "steps" => steps}
          },
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      master =
        create_admin("master-#{System.unique_integer([:positive])}@example.com", nil, ["*"])

      Map.merge(ctx, %{desk: workflow, master: master})
    end

    @window "[data-testid=builder-connect]"

    defp open_connect(view, node) do
      render_hook(view, "audit_fix", %{
        "rule" => "no_connection",
        "fix" => "connect",
        "targets" => "node:" <> node,
        "id" => node
      })
    end

    defp save(view) do
      view
      |> form(@window <> " form", %{
        "form" => %{"base_url" => "https://93.184.216.34", "secret" => "a-long-enough-secret"}
      })
      |> render_submit()

      render(view)
    end

    defp audit_text(view),
      do: view |> audit_read() |> LazyHTML.from_fragment() |> LazyHTML.text() |> unmarked()

    defp names(site),
      do:
        MishkaAutomation.Connection
        |> Ash.read!(tenant: site.id, authorize?: false)
        |> Enum.map(&to_string(&1.name))
        |> Enum.sort()

    # The window opens on the pressed finding's connection, and the other can be chosen in it.
    defp makes_orders(conn, ctx) do
      Req.Test.stub(MishkaAutomation.StepType.Net, &Req.Test.json(&1, %{"ok" => true}))
      {:ok, view, _html} = live(conn, Routes.builder_path(ctx.desk.id))
      render_hook(view, "set_rail_tab", %{"tab" => "audit"})
      missing = ~s(The connection "Orders" is not connected yet.)
      read = audit_text(view)
      assert read =~ missing
      assert read =~ "Connect it"

      open_connect(view, "read")
      assert has_element?(view, @window <> "[data-name=Orders]")

      for name <- ["Orders", "Help desk", "Orders"] do
        view |> element(~s(#{@window} button[phx-value-name="#{name}"])) |> render_click()
        assert has_element?(view, ~s(#{@window} input[name="form[name]"][value="#{name}"]))
      end

      refute has_element?(view, ~s(#{@window} [name="form[site_id]"]))
      save(view)

      refute has_element?(view, @window)
      assert view |> render() |> unmarked() =~ "Orders is connected."
      left = audit_text(view)
      refute left =~ missing
      assert left =~ ~s(The connection "Help desk" is not connected yet.)
      assert names(ctx.site) == ["Orders"]
    end

    test "opens the site's connection form, and the finding goes once it is made", ctx do
      makes_orders(ctx.conn, ctx)
    end

    test "makes it on the workflow's site for a master", ctx do
      build_conn_for_host() |> log_in(ctx.master) |> makes_orders(ctx)
    end

    test "a refused check keeps the window and says why, and nothing is saved", ctx do
      Req.Test.stub(MishkaAutomation.StepType.Net, &Plug.Conn.send_resp(&1, 401, "no"))
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.desk.id))
      open_connect(view, "ask")

      assert save(view) =~ "The check failed"
      assert has_element?(view, @window)
      assert names(ctx.site) == []
    end
  end

  defp open_window(view, ctx) do
    {:ok, session} = find_session(ctx.gate.id)
    start = Enum.find(session.document.nodes, &TriggerPart.trigger?/1).id

    render_hook(view, "audit_fix", %{
      "rule" => "answer_durable",
      "fix" => "memory",
      "targets" => "node:#{start}",
      "id" => start
    })
  end

  defp find_session(id) do
    EditorSessionState.tokens()
    |> Enum.map(&DocumentSession.fetch/1)
    |> Enum.find(&match?({:ok, %{resource_id: ^id}}, &1))
  end

  defp mode(ctx),
    do:
      MishkaAutomation.get_workflow!(ctx.gate.id, actor: ctx.admin, tenant: ctx.site.id).run_mode

  defp history(workflow_id) do
    {:ok, session} = find_session(workflow_id)
    session |> DocumentSession.entries() |> Enum.map(& &1.label)
  end

  # The Audit is a gervaz table: it keeps one newer read waiting behind the running one
  # (`MishkaGervaz.Messages.start_read/3`), so the second `render_async/1` waits on the read the
  # first one's answer started.
  defp audit_read(view) do
    render_async(view)
    render_async(view)
  end
end
