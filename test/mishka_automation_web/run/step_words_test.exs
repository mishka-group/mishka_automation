# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.StepWordsTest do
  @moduledoc """
  What the run's page says of a step while it works, waits and after a stop (#319): the lane, "What
  each step did" and the step's log say the same, from one place
  (`MishkaAutomationWeb.Run.StepWords`). A step works until the test ends it
  (`MishkaAutomation.Test.AtWork`).
  """
  # serve_localhost!/1 marks the CMS installed for the whole node, and the step types are plugged
  # into the node's event.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Spend, only: [usage!: 2]
  import MishkaCmsCore.Test.Admin
  import Phoenix.LiveViewTest, except: [open_browser: 1]

  require Ash.Query

  alias MishkaAutomation.Spend.Cut
  alias MishkaAutomation.{StepRun, Wait}
  alias MishkaAutomation.Test.AtWork
  alias MishkaAutomationWeb.Builder.{Live, StepLogs}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Run.{Page, StepWords}

  doctest StepWords

  @runs "/admin/dashboard/automation/runs/"

  setup do
    AtWork.listen()
    plug_in(:step_types, MishkaAutomation.Test.Hooks.AtWorkSteps)
  end

  setup :serve_localhost!
  setup :automation_site

  defp conn(ctx, :site_admin), do: build_conn_for_host() |> log_in(ctx.admin)

  defp conn(_ctx, :master) do
    ["admin:dashboard:*"]
    |> create_user_with_permissions!()
    |> then(&(build_conn_for_host() |> log_in(&1)))
  end

  defp run!(ctx, step, level \\ 4) do
    step =
      Map.merge(
        %{
          "id" => "first",
          "group" => "g",
          "type" => "test.at_work",
          "name" => "First",
          "retry" => %{"max_attempts" => 1}
        },
        step
      )

    draft = %{
      "meta" => %{"name" => "Words"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [step]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(level)

    start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
  end

  # The queues run in a process of their own, so the test acts while a step works.
  defp jobs, do: Task.async(fn -> drain() end)

  defp stop!(ctx, run) do
    run.id
    |> MishkaAutomation.get_run!(opts(ctx))
    |> MishkaAutomation.cancel_run!(%{reason: "Not now"}, opts(ctx))
  end

  defp card(ctx, run),
    do:
      Wait
      |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
      |> Ash.read_one!(opts(ctx))

  defp page(ctx, run, who) do
    {:ok, view, _html} = live(conn(ctx, who), @runs <> run.id <> "?step=first&tab=log")
    render_async(view)
    view
  end

  defp lane(ctx, run) do
    {:ok, read} = Page.read(run.id, ctx.admin)
    [step] = Page.lane(read)
    step
  end

  # What the step says in the lane of its workflow's own page, and in its drawer there.
  defp workflow_says(ctx, run, who) do
    {:ok, view, _html} = live(conn(ctx, who), Routes.workflow_path(run.workflow_id))
    render_async(view)
    row = view |> text("lane-step-first") |> words_of()
    view |> element("[data-testid=lane-step-first]") |> render_click()
    assert row =~ view |> text("step-drawer-state") |> words_of()
    row
  end

  defp words_of(html), do: html |> LazyHTML.from_fragment() |> LazyHTML.text() |> String.trim()

  defp text(view, testid),
    do: view |> element("[data-testid=#{testid}]") |> render() |> unmarked()

  defp says(view, testid, words), do: assert(text(view, testid) =~ words)
  defp never(view, testid, words), do: refute(text(view, testid) =~ words)

  defp logs(ctx, run) do
    StepLogs
    |> render_component(
      id: "logs",
      step: %{id: "first", data: %{"retry" => %{"max_attempts" => 5}}},
      session: %{resource_id: run.workflow_id},
      current_user: ctx.admin
    )
    |> unmarked()
  end

  defp canvas(ctx, run) do
    message = %Phoenix.Socket.Broadcast{payload: %{data: hd(step_runs(run, opts(ctx)))}}
    {:ok, drawn} = Live.overlay(message, %{run: %{id: run.id}}, %{actor: ctx.admin, token: nil})
    drawn.steps["first"]
  end

  for who <- [:site_admin, :master] do
    test "a step its level's card let run works, and a stop then stops it: #{who}", ctx do
      run = run!(ctx, %{}, 2)
      drain()
      assert %{at: :person, state: :wait} = lane(ctx, run)

      ctx |> card(run) |> MishkaAutomation.answer_wait!(%{"answer" => "approved"}, opts(ctx))
      jobs = jobs()
      assert_receive {:at_work, "first", working}

      assert %{at: :running, state: :run, meta: "working"} = lane(ctx, run)
      assert [%{state: :running, finished_at: nil}] = step_runs(run, opts(ctx))
      view = page(ctx, run, unquote(who))
      says(view, "run-step-result", "Working…")
      says(view, "run-log-working", "working on")
      assert logs(ctx, run) =~ "Running"
      assert canvas(ctx, run) == :running

      stop!(ctx, run)
      AtWork.finish(working, {:ok, %{outcome: "ok", output: %{}}})
      Task.await(jobs)
      drain()

      assert [%{state: :cancelled}] = step_runs(run, opts(ctx))
      assert %{state: :stopped, meta: nil} = lane(ctx, run)
      view = page(ctx, run, unquote(who))
      says(view, "run-step-result", "Stopped")
      says(view, "run-log-stands", "Stopped")
      says(view, "run-stopped-at-work", "may still have got the call")
      never(view, "run-step-result", "Waits for its time")
    end

    test "a failed try with another one to come waits for it, and a stop ends that: #{who}",
         ctx do
      run = run!(ctx, %{"retry" => %{"max_attempts" => 5, "backoff_seconds" => 60}})
      jobs = jobs()
      assert_receive {:at_work, "first", working}
      AtWork.finish(working, {:error, "Nobody answered."})
      Task.await(jobs)

      assert %{at: {:try, 2, 5}, state: :wait, meta: meta} = lane(ctx, run)
      assert unmarked(meta) == "waiting for try 2 of 5"
      view = page(ctx, run, unquote(who))
      says(view, "run-step-result", "Waiting for try 2 of 5: Nobody answered.")
      says(view, "run-log-stands", "Waiting for try 2 of 5")
      says(view, "run-record-state", "Waiting")
      assert logs(ctx, run) =~ "Waiting for try 2 of 5"
      assert canvas(ctx, run) == :waiting
      assert workflow_says(ctx, run, unquote(who)) =~ "Waiting for try 2 of 5"

      stop!(ctx, run)
      assert workflow_says(ctx, run, unquote(who)) =~ "Stopped here"
      assert %{state: :stopped, meta: nil} = lane(ctx, run)
      view = page(ctx, run, unquote(who))
      says(view, "run-step-result", "Nobody answered.")
      never(view, "run-step-result", "Waiting for try")
      says(view, "run-record-state", "Stopped")
      says(view, "run-log-stands", "Stopped")
      refute logs(ctx, run) =~ "Waiting for try"
    end

    test "a step stopped while it waits for its time says it is stopped: #{who}", ctx do
      run = run!(ctx, %{"type" => "delay", "settings" => %{"seconds" => 3600}})
      drain()
      assert %{at: :time, meta: "its time"} = lane(ctx, run)

      stop!(ctx, run)
      view = page(ctx, run, unquote(who))
      says(view, "run-step-result", "Stopped")
      says(view, "run-log-stands", "Stopped")
      never(view, "run-step-result", "Waits for its time")
      refute has_element?(view, "[data-testid=run-stopped-at-work]")
      refute logs(ctx, run) =~ "Waits for its time"
      assert canvas(ctx, run) == :not_reached
    end

    test "a step that runs another workflow says it waits for that one, not for its time: #{who}",
         ctx do
      called = run!(ctx, %{"type" => "delay", "settings" => %{"seconds" => 3600}}).workflow_id
      run = run!(ctx, %{"type" => "flow.subflow", "settings" => %{"workflow_id" => called}})
      drain()

      assert %{at: :called, state: :wait, meta: "the other workflow"} = lane(ctx, run)

      says(
        page(ctx, run, unquote(who)),
        "run-step-result",
        "Waits for the workflow it runs to end"
      )

      assert logs(ctx, run) =~ "Waits for the workflow it runs to end"
      assert workflow_says(ctx, run, unquote(who)) =~ "Waits for the workflow it runs to end"
      assert canvas(ctx, run) == :waiting
    end

    test "a step that asked outside its run says it waits for that answer: #{who}", ctx do
      plug_in(:step_types, MishkaAutomation.Test.Hooks.OutsideSteps)
      run = run!(ctx, %{"type" => "test.outside"})
      drain()

      assert %{at: :outside, state: :wait, meta: "an outside answer"} = lane(ctx, run)
      says(page(ctx, run, unquote(who)), "run-step-result", "Waits for an answer from outside")
      assert logs(ctx, run) =~ "Waits for an answer from outside"
      assert workflow_says(ctx, run, unquote(who)) =~ "Waits for an answer from outside"
    end

    test "a step stopped while it asks its model says the model may have got the call: #{who}",
         ctx do
      run = run!(ctx, %{"type" => "test.at_work_asking"})
      jobs = jobs()
      assert_receive {:at_work, "first", working}
      stop!(ctx, run)
      AtWork.finish(working, {:ok, %{outcome: "ok", output: %{}}})
      Task.await(jobs)
      drain()

      # What the process beside a cut call keeps of it (`MishkaAutomation.Spend.Cut`).
      [step_run] = step_runs(run, opts(ctx))
      call = [run_id: run.id, step_run_id: step_run.id]
      usage!(ctx.site, [key: "call" <> Cut.new_suffix(), cut: true] ++ call)

      view = page(ctx, run, unquote(who))
      says(view, "run-stopped-at-work", "The model may still have got the call.")
      says(view, "run-log-cut-call", "your provider may charge for it")
      says(view, "run-record-cost", "cost not known")

      # A call that ended before the stop is counted, and the cut one still is not.
      usage!(ctx.site, [cost: "0.034"] ++ call)
      view = page(ctx, run, unquote(who))
      says(view, "run-record-cost", "$0.034+")
    end
  end

  test "a stop between a card's answer and its step leaves the step stopped, not at work", ctx do
    run = run!(ctx, %{}, 2)
    drain()
    [waiting] = step_runs(run, opts(ctx))
    assert waiting.state == :waiting
    stop!(ctx, run)

    fields =
      Map.take(waiting, [:run_id, :step_id, :type, :visit, :attempt, :key, :execution_id])

    again =
      StepRun
      |> Ash.Changeset.for_create(:record, fields, tenant: ctx.site.id, authorize?: false)
      |> Ash.create!()

    assert %{state: :cancelled, finished_at: nil} = again
    assert again.id == waiting.id
  end

  test "recording a step that ended again leaves it as it ended", ctx do
    run = run!(ctx, %{})
    jobs = jobs()
    assert_receive {:at_work, "first", working}
    AtWork.finish(working, {:ok, %{outcome: "ok", output: %{}}})
    Task.await(jobs)
    [done] = step_runs(run, opts(ctx))

    fields = Map.take(done, [:run_id, :step_id, :type, :visit, :attempt, :key, :execution_id])

    again =
      StepRun
      |> Ash.Changeset.for_create(:record, fields, tenant: ctx.site.id, authorize?: false)
      |> Ash.create!()

    assert again.state == :succeeded
    assert again.finished_at == done.finished_at
  end
end
