# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunNoAnswerPageTest do
  @moduledoc """
  The page of a run that waited for somebody who never came: a coding task no agent took and a card
  nobody answered each went on by the path made for that. The page says so in a sentence, tells the
  waiting apart from the work, and never says that nobody had to be asked. A run that only waited for
  its time says how long.
  """
  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.StandInAgent
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{CodingTask, StepRun, Wait}
  alias MishkaAutomationWeb.Routes

  setup :serve_localhost!
  setup :automation_site

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    MishkaAutomation.Test.Work.reset()
  end

  defp start!(ctx, step, on) do
    draft = %{
      "meta" => %{"name" => "Asks first"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(key <- ~w(ask end), do: %{"key" => key, "name" => key}),
      "steps" => [
        Map.merge(step, %{"id" => "ask", "group" => "ask", "name" => "Ask"}),
        %{"id" => "after", "group" => "end", "type" => "test.work", "name" => "After"}
      ],
      "pipes" => [%{"from" => "ask", "to" => "end", "kind" => "failure", "on" => on}]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    run
  end

  # An hour goes by with nobody there: what the step waits on, and its first try, are more than an hour older.
  defp hour_later!(ctx, run) do
    ago = DateTime.add(DateTime.utc_now(), -65, :minute)
    all = [tenant: ctx.site.id, authorize?: false]

    for step_run <- StepRun |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(all),
        do: Ash.Seed.update!(step_run, %{inserted_at: ago})

    for task <- Ash.read!(CodingTask, all),
        do: Ash.Seed.update!(task, %{asked_at: DateTime.add(ago, -2, :day)})

    for wait <- Wait |> Ash.Query.filter(run_id == ^run.id and state == :open) |> Ash.read!(all),
        do: wait |> Ash.Changeset.for_update(:expire, %{}, all) |> Ash.update!()

    drain()
  end

  defp page(ctx, run) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), ctx.admin), Routes.run_path(run.id))
    render_async(view)
    view
  end

  defp finished(view) do
    view
    |> element("[data-testid=run-finished-text]")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> unmarked()
    |> String.trim()
  end

  test "a coding task no agent took says that nobody came, and which path it took", ctx do
    _agent = agent!(ctx, owner_id: ctx.admin.id)
    step = %{"type" => "agent.session", "settings" => %{"task" => "Name a city"}}
    run = start!(ctx, step, "late")
    hour_later!(ctx, run)

    view = page(ctx, run)
    said = ~s(Nobody answered "Ask" in time, so the run went on by the late path.)
    assert has_element?(view, "[data-testid=run-ended-on]", words(said))

    text = finished(view)
    assert text =~ ~r/^It took .+ of work and 1h [45]m of waiting, and cost/
    refute text =~ "Nobody had to be asked"
  end

  test "a card nobody answered says the same, and that it ended with no answer", ctx do
    step = %{
      "type" => "approval",
      "settings" => %{"prompt" => "Go on?", "answered_by" => ["role:admin"]}
    }

    run = start!(ctx, step, "rejected")
    hour_later!(ctx, run)

    view = page(ctx, run)
    said = ~s(Nobody answered "Ask" in time, so the run went on by the rejected path.)
    assert has_element?(view, "[data-testid=run-ended-on]", words(said))
    assert finished(view) =~ ~r/1h [45]m of waiting, and .+ One card ended with no answer\.$/
  end

  test "a Wait is told apart from the work", ctx do
    run = start!(ctx, %{"type" => "delay", "settings" => %{"seconds" => 60}}, "error")
    hour_later!(ctx, run)

    view = page(ctx, run)
    refute has_element?(view, "[data-testid=run-ended-on]")
    assert finished(view) =~ ~r/of work and 1h [45]m of waiting, and .+ Nobody had to be asked\.$/
  end
end
