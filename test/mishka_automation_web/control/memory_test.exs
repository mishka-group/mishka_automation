# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.MemoryTest do
  @moduledoc """
  The Control room's Memory runs part (#142): drawn only where memory runs are on; its rows are the
  site's memory workflows, a master on All sites seeing each row's site; every node's numbers
  reach the vital signs and each row; each control asks why, acts, keeps its row and offers Undo;
  a site admin controls their own site, a master on All sites picks a site first.
  """
  # The sites list is global; the part follows the node's PubSub.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Memory, MemoryAction}
  alias MishkaAutomation.Memory.{Control, Level, Nodes}
  alias MishkaCmsCore.Settings

  @path "/admin/dashboard/automation/control"

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site} = ctx do
    {:ok, _on} = Settings.put(Memory.sites_key(), [site.id])

    draft = %{
      "meta" => %{"name" => "Route a payment"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "said", "name" => "Said"}],
      "steps" => [
        %{
          "id" => "said",
          "group" => "said",
          "name" => "Said",
          "type" => "flow.log",
          "settings" => %{"message" => "paid"}
        }
      ],
      "pipes" => [],
      "limits" => %{"run_mode" => "memory"}
    }

    workflow =
      published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))

    %{workflow: workflow}
  end

  defp open(user) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), @path)
    render_async(view)
    view
  end

  defp text(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
  end

  defp level(site_id, node, in_flight, workflows) do
    Phoenix.PubSub.broadcast(
      MishkaCmsCore.PubSub,
      Level.topic(site_id),
      {:automation_memory_level,
       %{node: node, site_id: site_id, in_flight: in_flight, per_second: 7, workflows: workflows}}
    )
  end

  defp actions(site_id),
    do:
      MemoryAction
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.map(&{&1.scope, &1.kind, &1.reason})

  test "the part shows the site's memory workflows, and hides where memory runs are off", ctx do
    view = open(ctx.admin)

    assert has_element?(view, "[data-testid=control-memory]")

    assert has_element?(
             view,
             "[data-testid=memory-workflow-#{ctx.workflow.id}]",
             "Route a payment"
           )

    assert text(view, "[data-testid=memory-state-#{ctx.workflow.id}]") == "In memory"
    assert text(view, "[data-testid=control-memory-state]") == "In memory"

    {:ok, _off} = Settings.put(Memory.sites_key(), [])
    refute has_element?(open(ctx.admin), "[data-testid=control-memory]")
  end

  test "every node's numbers reach the vital signs and the row, each second", ctx do
    view = open(ctx.admin)
    id = ctx.workflow.id

    level(ctx.site.id, node(), 3, %{id => %{in_flight: 3, started: 10, ok: 9, failed: 1}})
    level(ctx.site.id, :b@host, 2, %{id => %{in_flight: 2, started: 5, ok: 5, refused: 4}})
    # A level message updates the row's numbers with a send_update, which the next render follows.
    render(view)
    render(view)

    assert unmarked(text(view, "[data-testid=control-memory-in-flight] [data-role=value]")) == "5"

    assert unmarked(text(view, "[data-testid=control-memory-per-second] [data-role=value]")) ==
             "14"

    assert unmarked(text(view, "[data-testid=control-memory-ended] [data-role=value]")) == "15"
    assert unmarked(text(view, "[data-testid=control-memory-refused] [data-role=value]")) == "4"
    assert unmarked(text(view, "[data-testid=memory-in-flight-#{id}]")) =~ "5 /"

    minute = text(view, "[data-testid=memory-minute-#{id}]")

    for part <- ["15 ended", "14 well", "1 failed", "4 refused"],
        do: assert(unmarked(minute) =~ part)

    "15 ended 14 well 1 failed 4 refused"
  end

  test "a level naming a workflow the table does not draw sends no number to a missing row",
       ctx do
    view = open(ctx.admin)
    # LiveView says at debug level that a send_update found no component.
    :ok = Logger.put_application_level(:phoenix_live_view, :debug)
    on_exit(fn -> Logger.delete_application_level(:phoenix_live_view) end)
    gone = Ecto.UUID.generate()

    log =
      ExUnit.CaptureLog.capture_log([level: :debug], fn ->
        level(ctx.site.id, node(), 1, %{gone => %{in_flight: 1, started: 2, ok: 2}})
        render(view)
        render(view)
      end)

    refute log =~ "send_update failed"
    assert text(view, "[data-testid=control-memory-ended] [data-role=value]") == "2"
  end

  test "a row's numbers go back to nothing once its node stops naming the workflow", ctx do
    view = open(ctx.admin)
    id = ctx.workflow.id

    level(ctx.site.id, node(), 1, %{id => %{in_flight: 1, started: 4, ok: 4, spilled: 2}})
    render(view)
    render(view)
    assert unmarked(text(view, "[data-testid=memory-minute-#{id}]")) =~ "2 ran durable"

    level(ctx.site.id, node(), 0, %{})
    render(view)
    render(view)
    assert unmarked(text(view, "[data-testid=memory-minute-#{id}]")) =~ "Nothing yet"
    assert unmarked(text(view, "[data-testid=memory-in-flight-#{id}]")) =~ "0 /"
  end

  test "a row says when its site's state holds over its own, and offers no press it overrides",
       ctx do
    view = open(ctx.admin)
    id = ctx.workflow.id

    view |> element("[data-testid=control-memory-pause]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "A bad deploy"})
    render(view)
    render_async(view)

    assert text(view, "[data-testid=memory-state-#{id}]") == "Paused by the site"
    refute has_element?(view, "[data-testid=memory-pause-#{id}]")
    refute has_element?(view, "[data-testid=memory-durable-#{id}]")
    assert has_element?(view, "[data-testid=memory-cancel-#{id}]")
  end

  test "a press of the state already kept, from a window left open, writes nothing", ctx do
    view = open(ctx.admin)
    other = open(ctx.admin)

    view |> element("[data-testid=control-memory-pause]") |> render_click()
    other |> element("[data-testid=control-memory-pause]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "First"})
    render_submit(other, "question_confirm", %{"reason" => "Second"})

    assert render(other) =~ "Its memory runs were already paused. Nothing changed."
    assert actions(ctx.site.id) == [{:site, :paused, "First"}]
  end

  test "Stop on a node with no other nodes names no other nodes", ctx do
    view = open(ctx.admin)

    view |> element("[data-testid=control-memory-cancel]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "A bad deploy"})

    html = render(view)
    assert html =~ "Stopped 0 memory runs."
    refute html =~ "the other nodes"
  end

  test "a row's control asks why, acts on the workflow, keeps the press and offers Undo", ctx do
    view = open(ctx.admin)
    id = ctx.workflow.id

    view |> element("[data-testid=memory-pause-#{id}]") |> render_click()
    assert unmarked(render(view)) =~ "Pause memory runs of Route a payment?"

    render_submit(view, "question_confirm", %{"reason" => "Too many orders"})

    assert Ash.get!(MishkaAutomation.Workflow, id, authorize?: false, tenant: ctx.site.id).memory_state ==
             :paused

    assert actions(ctx.site.id) == [{:workflow, :paused, "Too many orders"}]
    assert has_element?(view, "[data-testid=memory-on-#{id}]")

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    render(view)

    assert Ash.get!(MishkaAutomation.Workflow, id, authorize?: false, tenant: ctx.site.id).memory_state ==
             :on
  end

  test "Stop needs a why, and the site's controls act on the site", ctx do
    view = open(ctx.admin)

    view |> element("[data-testid=control-memory-cancel]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})
    assert actions(ctx.site.id) == []

    render_submit(view, "question_confirm", %{"reason" => "A bad deploy"})
    assert [{:site, :cancelled, "A bad deploy"}] = actions(ctx.site.id)

    view |> element("[data-testid=control-memory-pause]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})
    assert Control.site_state(ctx.site.id) == :paused
    assert text(view, "[data-testid=control-memory-state]") == "Paused"
    assert has_element?(view, "[data-testid=control-memory-on]")
  end

  test "a master on All sites sees each row's site and picks a site for its controls", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    view = open(master)
    id = ctx.workflow.id

    assert has_element?(view, "[data-testid=control-memory-pick]")
    refute has_element?(view, "[data-testid=control-memory-pause]")
    assert text(view, "[data-testid=memory-row] [data-testid=memory-site]") == ctx.site.name

    view |> element("[data-testid=memory-durable-#{id}]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})

    assert Ash.get!(MishkaAutomation.Workflow, id, authorize?: false, tenant: ctx.site.id).memory_state ==
             :durable

    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
    picked = open(master)
    assert has_element?(picked, "[data-testid=control-memory-pause]")
    refute has_element?(picked, "[data-testid=control-memory-pick]")

    # A master who picked one site still sees each row's site; a site admin needs no label.
    assert text(picked, "[data-testid=memory-row] [data-testid=memory-site]") == ctx.site.name
  end

  test "a site admin's rows carry no site label, and each row's site name is a title too", ctx do
    view = open(ctx.admin)

    assert has_element?(view, "[data-testid=memory-row]")
    refute has_element?(view, "[data-testid=memory-site]")

    master = create_user_with_permissions!(["admin:dashboard:*"])
    all = open(master)
    assert has_element?(all, "[data-testid=memory-row] span[title] [data-testid=memory-site]")
  end

  test "a site taken off the memory sites in another tab hides the part and its rows at once",
       ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    view = open(master)
    assert has_element?(view, "[data-testid=memory-workflow-#{ctx.workflow.id}]")

    {:ok, _off} = MishkaAutomation.Settings.Store.put(master, nil, Memory.sites_key(), [])
    refute has_element?(view, "[data-testid=control-memory]")

    {:ok, _on} =
      MishkaAutomation.Settings.Store.put(master, nil, Memory.sites_key(), [ctx.site.id])

    assert has_element?(view, "[data-testid=control-memory]")
  end

  describe "the Servers tab" do
    setup do
      on_exit(fn -> MishkaAutomation.Memory.Admission.open() end)
      Nodes.heard(Nodes.level(MapSet.new()))
      :ok
    end

    test "a master reads each server, stops it taking memory runs with a reason, and Undo takes them again",
         _ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = open(master)
      name = to_string(node())

      assert has_element?(view, "[data-testid=control-memory-tab-nodes]", words("Servers"))

      assert has_element?(
               view,
               "[data-testid='memory-node-#{name}']",
               words("This page's server")
             )

      view |> element("[data-testid='memory-node-close-#{name}']") |> render_click()
      assert unmarked(render(view)) =~ "Stop taking memory runs on #{name}?"
      render_submit(view, "question_confirm", %{"reason" => "A deploy"})

      assert MishkaAutomation.Memory.Admission.closed?()
      assert has_element?(view, "[data-testid='memory-node-closed-#{name}']")

      assert [%{kind: :closed, node: ^name, reason: "A deploy"}] =
               MemoryAction |> Ash.read!(authorize?: false) |> Enum.filter(&(&1.scope == :node))

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      render(view)
      refute MishkaAutomation.Memory.Admission.closed?()
      assert has_element?(view, "[data-testid='memory-node-close-#{name}']")
    end

    test "a server that takes memory runs again by its own button has no Undo left", _ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = open(master)
      name = to_string(node())

      view |> element("[data-testid='memory-node-close-#{name}']") |> render_click()
      render_submit(view, "question_confirm", %{"reason" => "A deploy"})
      assert has_element?(view, "[data-role=gervaz-toast-undo]")

      render_click(view, "memory_node", %{"node" => name, "do" => "opened"})
      render_submit(view, "question_confirm", %{"reason" => ""})
      refute MishkaAutomation.Memory.Admission.closed?()
      refute has_element?(view, "[data-role=gervaz-toast-undo]")
    end

    test "the Workflows and Servers switch is the Automation underlined tabs, switching in the browser",
         _ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = open(master)

      assert has_element?(
               view,
               "#control-memory-tabs[role=tablist] [role=tab][aria-selected=true]",
               "Workflows"
             )

      assert has_element?(
               view,
               "#control-memory-tabs [role=tab][aria-selected=false]",
               "Servers"
             )

      [click] =
        view
        |> element("[data-testid=control-memory-tab-nodes]")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("button")
        |> LazyHTML.attribute("phx-click")

      assert click =~ "#control-memory-pane-nodes"
      assert click =~ "aria-selected"
    end

    test "the Servers table sits inside the card's padding, its presses as wide as their words",
         _ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = open(master)

      assert has_element?(
               view,
               "#control-memory-pane-nodes.px-5.pb-5 [data-role=gervaz-table-frame]"
             )

      assert [tracks] =
               view
               |> element("#control-memory-pane-nodes")
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.query("[id$=_memory_nodes-grid]")
               |> LazyHTML.attribute("style")

      assert tracks =~ ~r/max-content;?$/
    end

    test "a site admin has no Servers tab and cannot press one", ctx do
      view = open(ctx.admin)
      name = to_string(node())

      refute has_element?(view, "[data-testid=control-memory-tab-nodes]")
      render_click(view, "memory_node", %{"node" => name, "do" => "closed"})
      refute render(view) =~ "Stop taking memory runs on"
      refute MishkaAutomation.Memory.Admission.closed?()
    end
  end
end
