# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.MemoryPanelTest do
  @moduledoc """
  "How it runs" on a memory workflow's Settings tab (#142): its state and presses with Undo, its
  live numbers, its cap and its memory limits saved with Undo, when it is full, the link to its kept
  memory runs, and this server's last failures, for a
  site admin and a master; a durable workflow has no panel, and a site whose memory runs are off
  says it runs durable.
  """
  # The sites list is global; the panel follows the node's PubSub.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Memory, MemoryAction, Workflow}
  alias MishkaAutomation.Memory.{Level, Plan, Stats}
  alias MishkaAutomation.Test.Leaving
  alias MishkaCmsCore.Settings

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site} = ctx do
    {:ok, _on} = Settings.put(Memory.sites_key(), [site.id])
    on_exit(fn -> Settings.put(Memory.sites_key(), []) end)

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
      "limits" => %{
        "run_mode" => "memory",
        "memory" => %{"on_full" => "spill", "keep_failure_input" => true}
      }
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    %{workflow: workflow}
  end

  defp open(user, workflow) do
    path = MishkaAutomationWeb.Routes.workflow_path(workflow.id, "settings")
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), path)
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

  defp limits_lines(site_id) do
    %{site_id: site_id, limit: 20, resource: to_string(MemoryAction)}
    |> MishkaCmsCore.Activity.Query.page()
    |> Enum.filter(&(&1.action == :memory_limits))
  end

  defp reread(ctx),
    do: Ash.get!(Workflow, ctx.workflow.id, authorize?: false, tenant: ctx.site.id)

  test "a site admin reads its state, numbers and when it is full, and pauses it with Undo",
       ctx do
    view = open(ctx.admin, ctx.workflow)
    id = ctx.workflow.id

    assert has_element?(view, "[data-testid=memory-panel]", words("How it runs: in memory"))
    assert unmarked(text(view, "[data-testid=memory-state-#{id}]")) == "In memory"

    assert unmarked(text(view, "[data-testid=memory-on-full]")) =~
             "a start past a limit runs durable"

    Phoenix.PubSub.broadcast(
      MishkaCmsCore.PubSub,
      Level.topic(ctx.site.id),
      {:automation_memory_level,
       %{
         node: node(),
         site_id: ctx.site.id,
         in_flight: 2,
         per_second: 3,
         workflows: %{
           id => %{{:ms, 1} => 5, {:ms, 7} => 1, in_flight: 2, started: 6, ok: 5, failed: 1}
         }
       }}
    )

    render(view)
    render(view)
    assert unmarked(text(view, "[data-testid=memory-minute-#{id}]")) =~ "6 ended"
    assert unmarked(text(view, "[data-testid=memory-time-#{id}]")) == "p50 ≤ 10 ms · p99 ≤ 1 s"
    assert unmarked(text(view, "[data-testid=memory-minute-#{id}]")) =~ "In the last minute"
    assert unmarked(text(view, "[data-testid=memory-in-flight-#{id}]")) =~ "In flight now / cap"

    view |> element("[data-testid=memory-pause-#{id}]") |> render_click()
    assert unmarked(render(view)) =~ "Why (optional)"
    render_submit(view, "question_confirm", %{"reason" => "Too many orders"})
    assert reread(ctx).memory_state == :paused

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    render(view)
    assert reread(ctx).memory_state == :on
  end

  test "a typed cap or limit is not left without asking", ctx do
    path = MishkaAutomationWeb.Routes.workflow_path(ctx.workflow.id)

    for {form, field} <- [
          {"[data-testid=memory-cap] form", "memory_at_once"},
          {"[id^=memory-limits-] form", "keep_failures"}
        ] do
      view = open(ctx.admin, ctx.workflow)
      refute Leaving.armed?(view)

      view |> form(form, %{"form" => %{field => "3"}}) |> render_change()
      assert Leaving.armed?(view)
      Leaving.leave(view, path <> "?tab=overview", step: true, patch: true)
      assert Leaving.asks?(view)
    end
  end

  test "its cap is saved with a kept press, and Undo puts the old one back", ctx do
    view = open(ctx.admin, ctx.workflow)

    view
    |> form("[data-testid=memory-cap] form", %{"form" => %{"memory_at_once" => "40"}})
    |> render_submit()

    assert reread(ctx).memory_at_once == 40

    assert unmarked(render(view)) =~
             "It runs at most 40 at once in memory, on all servers together."

    assert [%{kind: :cap, from: nil, to: "40"}] =
             Ash.read!(MemoryAction, tenant: ctx.site.id, authorize?: false)

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    render(view)
    assert reread(ctx).memory_at_once == nil
  end

  describe "its memory limits" do
    test "a site admin saves them into the draft with a kept press, and Undo puts them back",
         ctx do
      view = open(ctx.admin, ctx.workflow)
      id = ctx.workflow.id

      assert has_element?(view, "[data-testid=memory-limits-#{id}]", "from its next publish")

      view
      |> form("[data-testid=memory-limits-#{id}] form", %{
        "form" => %{
          "on_full" => "reject",
          "keep_failures" => "20",
          "keep_failure_input" => "false",
          "sample_every" => "5"
        }
      })
      |> render_submit()

      assert %{
               "on_full" => "reject",
               "keep_failures" => 20,
               "keep_failure_input" => false,
               "sample_every" => 5
             } = reread(ctx).draft["limits"]["memory"]

      assert render(view) =~ "Its memory limits are saved. They hold from its next publish."

      assert text(view, "[data-testid=memory-on-full]") =~
               "Its saved limits hold from its next publish."

      assert [%{kind: :limits, from: "spill,50,1000,input", to: "reject,20,5,no_input"}] =
               Ash.read!(MemoryAction, tenant: ctx.site.id, authorize?: false)

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      render(view)

      assert %{"on_full" => "spill", "keep_failure_input" => true, "keep_failures" => 50} =
               reread(ctx).draft["limits"]["memory"]
    end

    test "a save and its Undo each write a LIMITS line in the activity log, a master's too",
         ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])

      for {user, keep} <- [{ctx.admin, "20"}, {master, "30"}] do
        view = open(user, ctx.workflow)

        view
        |> form("[data-testid=memory-limits-#{ctx.workflow.id}] form", %{
          "form" => %{"keep_failures" => keep}
        })
        |> render_submit()

        view |> element("[data-role=gervaz-toast-undo]") |> render_click()
        render(view)
      end

      lines = limits_lines(ctx.site.id)
      assert [_, _, _, _] = lines
      assert Enum.all?(lines, &(unmarked(&1.badge_label) == "LIMITS"))
      assert Enum.all?(lines, &(&1.site_id == ctx.site.id))
      assert Enum.all?(lines, &(&1.source_id == ctx.workflow.id))
      assert Enum.count(lines, &(unmarked(&1.message) =~ "keeps its last 20 failures")) == 1
      assert Enum.count(lines, &(unmarked(&1.message) =~ "keeps its last 30 failures")) == 1
      assert Enum.count(lines, &(unmarked(&1.message) =~ "keeps its last 50 failures")) == 2

      assert Enum.map(lines, & &1.user_id) |> Enum.frequencies() == %{
               ctx.admin.id => 2,
               master.id => 2
             }
    end

    test "a save that changes nothing says so, keeps no line and offers no Undo; the cap's too",
         ctx do
      view = open(ctx.admin, ctx.workflow)

      view
      |> form("[data-testid=memory-limits-#{ctx.workflow.id}] form", %{
        "form" => %{"on_full" => "spill", "keep_failures" => "50"}
      })
      |> render_submit()

      assert render(view) =~ "Nothing changed."
      refute has_element?(view, "[data-role=gervaz-toast-undo]")

      view
      |> form("[data-testid=memory-cap] form", %{"form" => %{"memory_at_once" => ""}})
      |> render_submit()

      refute has_element?(view, "[data-role=gervaz-toast-undo]")
      assert Ash.read!(MemoryAction, tenant: ctx.site.id, authorize?: false) == []
      assert limits_lines(ctx.site.id) == []
    end

    test "a value out of range is refused and nothing is kept", ctx do
      before = reread(ctx).draft
      view = open(ctx.admin, ctx.workflow)

      view
      |> form("[data-testid=memory-limits-#{ctx.workflow.id}] form", %{
        "form" => %{"keep_failures" => "0"}
      })
      |> render_submit()

      assert reread(ctx).draft == before
      assert Ash.read!(MemoryAction, tenant: ctx.site.id, authorize?: false) == []
    end

    test "a master saves them on All sites, and the next publish runs on them", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = open(master, ctx.workflow)

      view
      |> form("[data-testid=memory-limits-#{ctx.workflow.id}] form", %{
        "form" => %{"on_full" => "reject", "sample_every" => "7"}
      })
      |> render_submit()

      published = MishkaAutomation.publish_workflow!(reread(ctx), opts(ctx))
      {:ok, plan} = Plan.fetch(published.live_version_id)
      assert %{on_full: "reject", sample_every: 7, keep_failure_input: true} = plan.memory
    end
  end

  test "follows its site's memory switch from another tab, with no reload", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    view = open(ctx.admin, ctx.workflow)
    id = ctx.workflow.id
    assert text(view, "[data-testid=memory-state-#{id}]") == "In memory"

    {:ok, _off} = MishkaAutomation.Settings.Store.put(master, nil, Memory.sites_key(), [])
    render(view)
    render(view)

    assert has_element?(view, "[data-testid=memory-panel-off]", "it runs durable until")

    assert text(view, "[data-testid=memory-state-#{id}]") ==
             "Runs durable: memory is off for this site"

    {:ok, _on} =
      MishkaAutomation.Settings.Store.put(master, nil, Memory.sites_key(), [ctx.site.id])

    render(view)
    render(view)
    refute has_element?(view, "[data-testid=memory-panel-off]")
    assert text(view, "[data-testid=memory-state-#{id}]") == "In memory"
  end

  test "on another tab, its numbers go to no panel that is not drawn", ctx do
    path = MishkaAutomationWeb.Routes.workflow_path(ctx.workflow.id, "runs")
    {:ok, view, _html} = live(log_in(build_conn_for_host(), ctx.admin), path)
    # LiveView says at debug level that a send_update found no component.
    :ok = Logger.put_application_level(:phoenix_live_view, :debug)
    on_exit(fn -> Logger.delete_application_level(:phoenix_live_view) end)

    log =
      ExUnit.CaptureLog.capture_log([level: :debug], fn ->
        Phoenix.PubSub.broadcast(
          MishkaCmsCore.PubSub,
          Level.topic(ctx.site.id),
          {:automation_memory_level,
           %{
             node: node(),
             site_id: ctx.site.id,
             in_flight: 1,
             per_second: 1,
             workflows: %{ctx.workflow.id => %{in_flight: 1, started: 1, ok: 1}}
           }}
        )

        render(view)
        render(view)
      end)

    refute log =~ "send_update failed"
  end

  test "links to its kept memory runs on the Runs page", ctx do
    view = open(ctx.admin, ctx.workflow)
    id = ctx.workflow.id

    assert has_element?(
             view,
             ~s([data-testid=memory-sampled-runs-#{id}][href*="mode=memory"][href*="workflow=#{id}"])
           )
  end

  test "this server's last failures, with the input for one who may control it", ctx do
    plan = Plan.cached(ctx.workflow.live_version_id)

    Stats.failed(plan, :failed, %{step: "said", error: %{message: "The bank said no."}}, %{
      key: "evt-9",
      input: %{"amount" => 12}
    })

    view = open(ctx.admin, ctx.workflow)
    render_async(view)

    assert has_element?(view, "[data-testid=memory-failures]", "The bank said no.")
    assert has_element?(view, "[data-testid=memory-failures]", "evt-9")
    assert has_element?(view, "[data-testid=memory-failures]", "Show the input")
  end

  test "a failure kept while the page is open joins Last failures with the next numbers", ctx do
    plan = Plan.cached(ctx.workflow.live_version_id)
    id = ctx.workflow.id
    view = open(ctx.admin, ctx.workflow)
    refute has_element?(view, "[data-testid=memory-failures]", "The bank said no.")

    Stats.failed(plan, :failed, %{step: "said", error: %{message: "The bank said no."}}, %{
      key: "evt-10"
    })

    send(view.pid, {:memory_numbers, [workflow_id: id, in_flight: 0, counts: Stats.counts(id)]})
    # the first render hands the numbers to the tab, the second the table's read it asked for
    render(view)
    render(view)
    render_async(view)

    assert has_element?(view, "[data-testid=memory-failures]", "The bank said no.")
  end

  test "a master reads and controls it on All sites", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    view = open(master, ctx.workflow)
    id = ctx.workflow.id

    view |> element("[data-testid=memory-durable-#{id}]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})
    assert reread(ctx).memory_state == :durable
  end

  test "an archived workflow's presses rest and say why, but what is in flight can still be stopped",
       ctx do
    id = ctx.workflow.id
    MishkaAutomation.archive_workflow!(ctx.workflow, opts(ctx))
    view = open(ctx.admin, ctx.workflow)
    why = ~s([title^="It is archived, so nothing here starts or changes it."] )

    for button <- ["memory-pause-#{id}", "memory-durable-#{id}", "memory-cap-save"],
        do: assert(has_element?(view, why <> "[data-testid=#{button}][disabled]"), button)

    assert has_element?(view, why <> "[data-testid=memory-limits-save][disabled]")

    view |> element("[data-testid=memory-cancel-#{id}]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})
    refute unmarked(render(view)) =~ "can't be changed"
    assert reread(ctx).memory_state == :on
  end

  test "a site taken off the memory sites says it runs durable, and a durable workflow has no panel",
       ctx do
    {:ok, _off} = Settings.put(Memory.sites_key(), [])
    view = open(ctx.admin, ctx.workflow)
    assert has_element?(view, "[data-testid=memory-panel-off]", "it runs durable until")

    assert has_element?(
             view,
             "[data-testid=memory-panel] h2",
             "durable until memory runs are on for this site"
           )

    assert text(view, "[data-testid=memory-state-#{ctx.workflow.id}]") ==
             "Runs durable: memory is off for this site"

    durable = create_workflow!(%{project_id: ctx.project.id, name: "Durable"}, opts(ctx))
    refute has_element?(open(ctx.admin, durable), "[data-testid=memory-panel]")
  end
end
