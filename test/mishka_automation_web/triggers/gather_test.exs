# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomationWeb.Triggers.GatherTest do
  @moduledoc """
  A trigger that gathers (#344), as people meet it: its caller hears that the call is kept (and 429
  once too many wait), a master and the site's admin tick "Gather events" in the trigger's form and
  read on its card what it does and how many wait, and a gathered run says how many events it holds
  and opens their list. The Audit says when nothing goes through them.
  """

  # serve_localhost!/1 caches the master site for the whole node, and so are the inbox's counts.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Run, Signal}
  alias MishkaAutomation.Triggers.{Gather, Secret, TurnedAway}
  alias MishkaAutomation.Workflow.{Definition, Draft}
  alias MishkaCmsCore.Settings

  @root "/admin/dashboard/automation/workflows"

  setup :serve_localhost!

  setup %{site: site} do
    on_exit(fn -> for table <- [Gather, TurnedAway], do: :ets.delete_all_objects(table) end)
    ctx = live_workflow(%{"type" => "manual"}, site: site)
    opts = [actor: ctx.admin, tenant: site.id]

    trigger =
      MishkaAutomation.add_trigger!(
        %{
          workflow_id: ctx.workflow.id,
          type: "webhook",
          settings: %{"gather" => true, "gather_most" => 25}
        },
        opts
      )

    master = create_user_with_permissions!(["*"])
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, site.id)

    Map.merge(ctx, %{
      opts: opts,
      trigger: trigger,
      secret: trigger.__metadata__.secret,
      conns: for(person <- [ctx.admin, master], do: log_in(build_conn_for_host(), person))
    })
  end

  defp call(ctx, number, size \\ 1) do
    body = JSON.encode!(%{"order" => number, "note" => String.duplicate("a", size)})
    at = to_string(System.system_time(:second))

    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("x-mishka-timestamp", at)
    |> put_req_header("x-mishka-event-id", "order-#{number}")
    |> put_req_header("x-mishka-signature", "sha256=" <> Secret.signature(ctx.secret, at, body))
    |> post("/webhooks/automation/#{ctx.trigger.id}/#{ctx.trigger.secret_hint}", body)
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    view
  end

  defp gather!(ctx) do
    {:ok, _runs} =
      MishkaAutomation.Trigger
      |> Ash.get!(ctx.trigger.id, authorize?: false, tenant: ctx.site.id)
      |> Gather.drain(false)
  end

  defp all(resource, ctx), do: Ash.read!(resource, authorize?: false, tenant: ctx.site.id)

  test "a call is kept, a repeat is said, and 429 answers once too many wait", ctx do
    assert json_response(call(ctx, 1), 202) == %{"result" => "gathered"}
    assert %{"result" => "repeated"} = json_response(call(ctx, 1), 200)
    assert all(Run, ctx) == []
    assert [%{outcome: :repeated}] = all(Signal, ctx)

    # A thousand may wait; a call of 900 KB takes the room of ninety.
    Settings.put("automation.triggers.starts_wait_most", 100, site_id: ctx.site.id)
    :ets.delete_all_objects(Gather)
    statuses = for number <- 2..16, do: call(ctx, number, 900_000).status
    assert Enum.frequencies(statuses) == %{202 => 12, 429 => 3}

    {conn, queries} = queries(fn -> call(ctx, 17) end)
    assert get_resp_header(conn, "retry-after") == ["60"]
    refute Enum.any?(queries, &(&1 && &1 =~ "automation"))

    # A run takes no more than 10 MB, so the last one waits for the next.
    gather!(ctx)
    assert [%{gathered: 12}] = all(Run, ctx)
    gather!(ctx)
    assert ctx |> then(&all(Run, &1)) |> Enum.map(& &1.gathered) |> Enum.sort() == [1, 12]
  end

  test "a master and the site's admin switch it on for a trigger and read what waits", ctx do
    for {conn, event} <-
          Enum.zip(ctx.conns, ["cms_core:media:after_create", "cms_core:media:after_update"]) do
      view = open(conn, "#{@root}/#{ctx.workflow.id}?tab=triggers")
      view |> element("[data-testid=triggers-add]") |> render_click()
      form = element(view, "#trigger-window form")
      refute has_element?(view, "#trigger-window form", "Gather events")
      render_change(form, %{"form" => %{"kind" => "event", "event" => event}})
      assert has_element?(view, "#trigger-window form", "Gather events")
      refute has_element?(view, "#trigger-window form", "Seconds the first event waits")

      render_change(form, %{"form" => %{"kind" => "event", "event" => event, "gather" => "true"}})
      assert has_element?(view, "#trigger-window form", "Seconds the first event waits")

      render_submit(form, %{
        "form" => %{
          "kind" => "event",
          "event" => event,
          "gather" => "true",
          "gather_most" => "500",
          "gather_seconds" => "120"
        }
      })

      render(view)
      assert view |> render() |> unmarked() =~ "Gathers up to 500 events or 2 minutes"
      assert view |> render() |> unmarked() =~ "Gathers up to 25 events or 10 seconds"
    end

    for number <- 1..3, do: call(ctx, number)

    for conn <- ctx.conns do
      tab = open(conn, "#{@root}/#{ctx.workflow.id}?tab=triggers")
      said = tab |> element("[data-testid=triggers-waiting]") |> render() |> unmarked()
      assert said =~ "3 events wait to be gathered."
      list = open(conn, @root)

      assert list |> element("[data-testid=workflow-waiting]") |> render() =~
               "wait to be gathered"
    end
  end

  test "a gathered run says how many events it holds and lists them, 20 at a time, with a search",
       ctx do
    for number <- 1..25, do: call(ctx, number)
    gather!(ctx)
    assert [run] = all(Run, ctx)

    for conn <- ctx.conns do
      view = open(conn, "/admin/dashboard/automation/runs/#{run.id}")
      fact = element(view, "[data-testid=run-fact-press-events]")
      assert fact |> render() |> unmarked() =~ "25 events"
      render_click(fact)
      settled(view)
      assert shown(view) == 20
      assert has_element?(view, "#run-events-window", "order: 1 ")

      view |> element("#run-events-window button", "Load") |> render_click()
      settled(view)
      assert shown(view) == 25
    end

    # Nobody of another site reads them.
    other = live_workflow(%{"type" => "manual"}, site: create_site!())
    assert MishkaAutomation.GatheredItem.rows(run.id, nil, other.admin) == {:ok, []}

    assert {:ok, [%{position: 25}]} =
             MishkaAutomation.GatheredItem.rows(run.id, "\"ORDER\":25", ctx.admin)
  end

  # A table reads its rows one message after it is drawn.
  defp settled(view), do: for(_message <- 1..2, do: render(view))

  defp shown(view),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=gathered-event]")
      |> Enum.count()

  describe "the Audit" do
    defp built(start, items) do
      Draft.definition(%{
        "meta" => %{"name" => "Sync"},
        "triggers" => [%{"type" => "event", "settings" => start}],
        "groups" => [
          %{
            "key" => "main",
            "name" => "Main",
            "mode" => "for_each",
            "rules" => %{"items" => items}
          }
        ],
        "steps" => [
          %{
            "id" => "one",
            "name" => "One",
            "group" => "main",
            "type" => "flow.log",
            "settings" => %{"message" => "{{item.title}}"}
          }
        ]
      })
    end

    defp unread(definition),
      do: for(%{rule: "gather_unread"} = found <- Definition.warnings(definition), do: found)

    test "warns when no For each goes through what a start gathers" do
      event = "cms_core:media:after_create"
      gathers = %{"event" => event, "gather" => true}
      {:ok, reads} = built(gathers, "input.items")
      assert unread(reads) == []

      {:error, errors} = built(gathers, "input.tags")
      assert Enum.any?(errors, &(unmarked(&1.message) =~ "they are a list under input.items"))

      once =
        put_in(reads, [Access.key(:steps)], Enum.reject(reads.steps, &(&1.type == "for_each")))

      assert [%{trigger: 1, message: message}] = unread(once)
      assert message =~ "the steps run once, not once for each event"

      few = put_in(reads, [Access.key(:limits), Access.key(:max_steps)], 100)
      found = for %{rule: "gather_less"} = found <- Definition.warnings(few), do: found.message
      assert [said] = found

      assert unmarked(said) =~
               ~r/gathers up to 1,000 events, but one run can go through 9\d of them/

      assert [listed] = for(%{rule: "list_less"} = found <- Definition.warnings(few), do: found)
      assert %{group: "main", message: line} = listed

      assert unmarked(line) =~
               ~r/takes up to 1,000 items, but the workflow's own limit of 100 step runs stops a list of more than 9\d/

      rules = Enum.map(Definition.warnings(reads), & &1.rule)
      refute "gather_less" in rules
      refute "list_less" in rules
    end
  end
end
