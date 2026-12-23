# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomationWeb.Triggers.FloodTest do
  @moduledoc """
  A flood at the webhook's door (#343): a call past the starts that may wait is answered 429 with
  `retry-after` before any row is written, a flood of calls nobody signed cannot fill the signals,
  and the pages say what waits, what was turned away and what waited too long, to a master and to
  the site's admin.
  """

  # serve_localhost!/1 caches the master site for the whole node, and the counts are the node's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Repo, Run, Signal, StartCount, Workflow}
  alias MishkaAutomation.Test.Engine
  alias MishkaAutomation.Triggers.{Secret, TurnedAway}
  alias MishkaCmsCore.Settings

  @root "/admin/dashboard/automation/workflows"

  setup :serve_localhost!

  setup %{site: site} do
    on_exit(fn -> :ets.delete_all_objects(TurnedAway) end)
    ctx = live_workflow(%{"type" => "manual"}, site: site)
    opts = [actor: ctx.admin, tenant: site.id]

    trigger =
      MishkaAutomation.add_trigger!(
        %{workflow_id: ctx.workflow.id, type: "webhook", settings: %{"verify" => "hmac_sha256"}},
        opts
      )

    MishkaAutomation.update_workflow_settings!(ctx.workflow, %{starts_wait_most: 100}, opts)
    Settings.put("automation.triggers.per_minute", 1, site_id: site.id)

    master = create_user_with_permissions!(["*"])
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, site.id)

    Map.merge(ctx, %{
      opts: opts,
      trigger: trigger,
      secret: trigger.__metadata__.secret,
      conns: for(person <- [ctx.admin, master], do: log_in(build_conn_for_host(), person))
    })
  end

  defp call(ctx, number, signature \\ nil) do
    body = JSON.encode!(%{"order" => number, "lines" => [%{"sku" => "A-1"}]})
    at = to_string(System.system_time(:second))

    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("x-mishka-timestamp", at)
    |> put_req_header("x-mishka-event-id", "order-#{number}")
    |> put_req_header(
      "x-mishka-signature",
      "sha256=" <> (signature || Secret.signature(ctx.secret, at, body))
    )
    |> post("/webhooks/automation/#{ctx.trigger.id}/#{ctx.trigger.secret_hint}", body)
  end

  defp all(resource, ctx), do: Ash.read!(resource, authorize?: false, tenant: ctx.site.id)

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    view
  end

  test("2,000 calls: one starts, 100 wait, the rest hear 429 and leave one counted row", ctx,
    do: flood(ctx, 2_000)
  )

  @tag :scale
  test("20,000 calls leave no more behind them", ctx,
    do: IO.puts("20,000 calls took #{flood(ctx, 20_000)} s")
  )

  defp flood(ctx, calls) do
    {microseconds, answers} =
      :timer.tc(fn -> 1..calls |> Enum.map(&call(ctx, &1).status) |> Enum.frequencies() end)

    assert answers == %{202 => 101, 429 => calls - 101}

    TurnedAway.flush()
    assert Enum.count(all(Run, ctx)) == 101
    assert Enum.count(all(Signal, ctx)) == 101
    assert ctx |> counts() |> Enum.sum_by(& &1.turned_away) == calls - 101

    # A row for each minute the flood lasted.
    minutes = div(microseconds, 60_000_000)
    assert Enum.count(counts(ctx)) <= minutes + 2
    Float.round(microseconds / 1_000_000, 1)
  end

  defp counts(ctx), do: all(StartCount, ctx)

  test "a call past the starts that may wait is told to come again, and reads and writes nothing",
       ctx do
    for number <- 1..101, do: assert(json_response(call(ctx, number), 202))
    # The first past it asks the database, under the site's lock; no row is written.
    call(ctx, 102)
    {conn, queries} = queries(fn -> call(ctx, 103) end)

    assert json_response(conn, 429) == %{"error" => "busy", "reason" => "starts_waiting"}
    assert get_resp_header(conn, "retry-after") == ["60"]
    refute Enum.any?(queries, &(&1 && &1 =~ "automation"))
  end

  test "a flood of calls nobody signed writes 60 signals a minute and is counted", ctx do
    for number <- 1..80, do: assert(json_response(call(ctx, number, "00"), 401))
    TurnedAway.flush()

    assert Enum.count(all(Signal, ctx)) == 60
    assert [%{unlogged: 20, turned_away: 0}] = counts(ctx)
    assert all(Run, ctx) == []

    # The signed ones still come in.
    assert json_response(call(ctx, 81), 202)

    for conn <- ctx.conns do
      view = open(conn, "#{@root}/#{ctx.workflow.id}?tab=triggers")
      refute has_element?(view, "[data-testid=triggers-waiting-line]")

      assert view |> element("[data-testid=triggers-unlogged]") |> render() |> unmarked() =~
               "20 more calls started nothing today"
    end
  end

  test "a master and the site's admin read what waits, was turned away and waited too long",
       ctx do
    for conn <- ctx.conns do
      refute has_element?(open(conn, @root), "[data-testid=workflow-waiting]")
    end

    for number <- 1..106, do: call(ctx, number)
    TurnedAway.flush()

    [old | _] = Run |> all(ctx) |> Enum.filter(&(&1.state == :held)) |> Enum.sort_by(& &1.id)

    Repo.query!(
      "UPDATE mishka_automation_runs SET inserted_at = inserted_at - interval '25 hours' WHERE id = $1",
      [Ecto.UUID.dump!(old.id)]
    )

    :ok = MishkaAutomation.Triggers.Waiting.sweep(ctx.site.id)

    for conn <- ctx.conns do
      lines =
        conn
        |> open("#{@root}/#{ctx.workflow.id}?tab=triggers")
        |> element("[data-testid=triggers-waiting]")
        |> render()
        |> unmarked()

      assert lines =~ "99 starts wait. The oldest has waited"
      assert lines =~ "5 calls were turned away in the last minute: 100 starts already wait."
      assert lines =~ "1 start waited too long today and was not started."

      assert conn |> open(@root) |> element("[data-testid=workflow-waiting]") |> render() =~
               "starts wait"

      # The one that was lost says why, and starts again with what came.
      run = open(conn, "/admin/dashboard/automation/runs/#{old.id}")
      assert run |> render() |> unmarked() =~ "It waited 24 hours and was not started."
      run |> element("[data-testid=run-again]") |> render_click()
      run |> form("#run-again-form-1-form") |> render_submit()
    end

    again = Run |> all(ctx) |> Enum.filter(&(&1.input == old.input and &1.id != old.id))
    assert Enum.count(again) == 2
    assert Enum.all?(again, &(&1.started_by_kind != :webhook))
  end

  test "a workflow whose run waits says what it waits for, and stopping it says nothing ran",
       ctx do
    for number <- 1..3, do: call(ctx, number)
    Engine.drain()
    [begun, one, two] = Run |> all(ctx) |> Enum.sort_by(& &1.id)

    # The first run still goes, so the workflow runs, though its newest run waits.
    page = open(hd(ctx.conns), "#{@root}/#{ctx.workflow.id}")
    assert has_element?(page, "[data-testid=workflow-banner][data-kind=held]")
    assert page |> element("[data-testid=workflow-state]") |> render() =~ "Running"
    MishkaAutomation.cancel_run!(begun, ctx.opts)

    for {conn, run} <- Enum.zip(ctx.conns, [one, two]) do
      page = open(conn, "#{@root}/#{ctx.workflow.id}")
      banner = page |> element("[data-testid=workflow-banner]") |> render() |> unmarked()
      assert banner =~ "waits its turn"
      assert banner =~ "start at most 1 runs a minute"
      refute has_element?(page, "[data-testid=workflow-progress]")
      assert page |> element("[data-testid=workflow-state]") |> render() =~ "Waits its turn"
      assert conn |> open(@root) |> render() |> unmarked() =~ "Its newest run waits its turn"

      view = open(conn, "/admin/dashboard/automation/runs/#{run.id}")
      view |> element("[data-testid=run-stop]") |> render_click()
      assert view |> render() |> unmarked() =~ "It waits its turn, so nothing of it ran"
      render_submit(view, "question_confirm", %{"reason" => ""})
      render_async(view)
      stopped = view |> element("[data-panel=stopped]") |> render() |> unmarked()
      assert stopped =~ "Stopped before it began"
      assert stopped =~ "Nothing of it ran."
    end
  end

  test "an event its Only when does not match is counted on its card, and writes nothing", ctx do
    trigger = listening(ctx, ~s(status is "paid"))

    fire = fn number, status ->
      MishkaAutomation.signal_triggers!(
        "shop:order:paid",
        %{type: "event", payload: %{"status" => status}, event_id: "order-#{number}"},
        tenant: ctx.site.id,
        context: %{private: %{ash_oban?: true}}
      )
    end

    fire.(1, "open")
    assert {0, []} = queries(fn -> fire.(2, "open") end)
    fire.(3, "open")
    TurnedAway.flush()

    assert [%{unmatched: 3, turned_away: 0, unlogged: 0}] = counts(ctx)

    for conn <- ctx.conns do
      view = open(conn, "#{@root}/#{ctx.workflow.id}?tab=triggers")
      card = view |> element("[data-testid=trigger-#{trigger.id}]") |> render() |> unmarked()
      assert card =~ "last: never"
      assert card =~ "Its event came 3 times today and"
      assert card =~ "did not match, so nothing started."
    end

    # The open card follows, and one that matches starts a run.
    view = open(hd(ctx.conns), "#{@root}/#{ctx.workflow.id}?tab=triggers")
    fire.(4, "open")
    assert 1 = fire.(5, "paid")
    TurnedAway.flush()
    render_async(view)
    assert view |> render() |> unmarked() =~ "Its event came 4 times today"
  end

  test "what was counted of a trigger deleted since is forgotten without a word", ctx do
    trigger = listening(ctx, ~s(status is "paid"))
    TurnedAway.count(trigger, :unmatched)

    Repo.query!("DELETE FROM mishka_automation_triggers WHERE id = $1", [
      Ecto.UUID.dump!(trigger.id)
    ])

    refute ExUnit.CaptureLog.capture_log(&TurnedAway.flush/0) =~ trigger.id
    assert counts(ctx) == []
  end

  defp listening(ctx, only) do
    MishkaAutomation.add_trigger!(
      %{
        workflow_id: ctx.workflow.id,
        type: "event",
        settings: %{"event" => "shop:order:paid", "only_when" => only}
      },
      ctx.opts
    )
  end

  test "a master and the site's admin set how many may wait and for how long", ctx do
    for {conn, most, hours} <- [
          {hd(ctx.conns), "1000", "4"},
          {List.last(ctx.conns), "5000", "1"}
        ] do
      view = open(conn, "#{@root}/#{ctx.workflow.id}?tab=settings")
      assert render(view) =~ "Starts that may wait"
      assert render(view) =~ "A start waits at most"

      view
      |> form("[id^=workflow-settings] form")
      |> render_submit(%{"form" => %{"starts_wait_most" => most, "starts_wait_hours" => hours}})

      workflow = Ash.get!(Workflow, ctx.workflow.id, authorize?: false, tenant: ctx.site.id)

      assert {to_string(workflow.starts_wait_most), to_string(workflow.starts_wait_hours)} ==
               {most, hours}
    end
  end
end
