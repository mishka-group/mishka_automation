# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunHeldPageTest do
  @moduledoc """
  A run held by a budget (#287) on One run and on Runs, for a site admin and a master: the panel
  names the budget and links it, the pill and the State filter say it, the tile counts it with the
  running ones, Stop ends it, and the page moves on by itself when the run goes on.
  """
  # serve_localhost!/1 caches the master site for the node, a step type is plugged in on a global
  # event, and its calls are counted in a named table.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Spend
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Test.{AI, Held}
  alias MishkaAutomation.Wait
  alias MishkaAutomationWeb.Builder.{Live, StepLogs}
  alias MishkaAutomationWeb.Run.Page

  @root "/admin/dashboard/automation/runs"

  setup :serve_localhost!

  setup :automation_site

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.HeldSteps)
    Held.reset()
  end

  defp held!(ctx, id) do
    draft = %{
      "meta" => %{"name" => "Holds"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [%{"id" => "ask", "group" => "main", "type" => "test.held", "name" => "Draft"}]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    input = %{"held_by" => id, "holds" => 1}
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp release!(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open)
    |> Ash.read_one!(opts(ctx))
    |> Ash.Changeset.for_update(:release, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.update!()

    drain()
  end

  defp master_conn do
    ["admin:dashboard:*"]
    |> create_user_with_permissions!()
    |> then(&(build_conn_for_host() |> log_in(&1)))
  end

  for who <- [:site_admin, :master] do
    test "One run says what holds it, links the budget, and moves on by itself: #{who}", ctx do
      conn = if unquote(who) == :master, do: master_conn(), else: ctx.conn
      budget = budget!(ctx.site, period: :day, cap: 10)
      run = held!(ctx, budget.id)

      {:ok, view, _html} = live(conn, "#{@root}/#{run.id}")
      assert has_element?(view, "[data-panel=budget]", words("Held by a budget: draft"))

      assert has_element?(
               view,
               "[data-testid=run-held-by]",
               words("Held by the site's budget of the day")
             )

      assert has_element?(
               view,
               "[data-testid=run-held-budget]",
               words(
                 "The run keeps its place. It goes on when the budget is raised or the day ends."
               )
             )

      assert has_element?(view, "[data-testid=run-open-budget][href*='budget=#{budget.id}']")

      release!(ctx, run)
      render(view)
      assert has_element?(view, "[data-panel=finished]")
    end
  end

  test "its step row, its journal, and the builder's panel and Logs say the budget, not a time",
       ctx do
    run = held!(ctx, budget!(ctx.site, cap: 10).id)
    {:ok, view, _html} = live(ctx.conn, "#{@root}/#{run.id}")

    assert has_element?(view, "[data-testid=run-step-result]", "Waits for room in a budget")
    refute has_element?(view, "[data-testid=run-step-result]", "Waits for its time")
    assert has_element?(view, "[data-testid=run-journal-line]", ~r/Held: .*keeps its place/)

    ctx_open = %{id: run.workflow_id, actor: ctx.admin}
    assert {:ok, %{run: %{waits_for: :budget} = drawn}} = Live.overlay(:opened, %{}, ctx_open)
    assert unmarked(Live.line(drawn)) =~ ~s(held by a budget at "Draft")

    logs =
      render_component(StepLogs,
        id: "logs",
        step: %{id: "ask"},
        session: %{resource_id: run.workflow_id},
        current_user: ctx.admin
      )

    assert logs =~ "Waits for room in a budget"
  end

  test "a provider's cap is named with its Limits, and a person who may read neither hears it in general",
       ctx do
    %{provider: provider} = AI.provider!(AI.stand_in!(), actor: ctx.admin, tenant: ctx.site.id)
    run = held!(ctx, provider.id)
    {:ok, read} = Page.read(run.id, ctx.admin)
    assert Page.panel(read) == :budget
    assert [%{state: :wait, meta: "a budget"}] = Page.lane(read)

    assert %{title: title, goes_on: goes_on, path: path} = Page.held_by(read, ctx.admin)
    assert unmarked(title) == "Held by #{provider.name}'s cap of the month"
    assert unmarked(goes_on) =~ "when the cap is raised or the month ends"
    assert path =~ provider.slug

    viewer =
      create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

    assert Page.held_by(read, viewer) == nil
  end

  test "Runs says it in a pill and a line, keeps to it by the filter, and counts it as running",
       ctx do
    run = held!(ctx, budget!(ctx.site, cap: 10).id)

    assert %{running: 1, waiting: 0} = RunList.run_counts(ctx.admin, "today")

    {:ok, view, _html} = live(ctx.conn, @root <> "?state=budget")
    render_async(view)
    render_async(view)
    assert has_element?(view, "[data-testid=run-number]", "#{run.number}")

    assert has_element?(
             view,
             "[data-testid=run-progress-line]",
             words("held by a budget at \"Draft\"")
           )

    release!(ctx, run)
    assert %{running: 0} = RunList.run_counts(ctx.admin, "today")
  end

  test "stopped by a person, it waits for nothing", ctx do
    run = held!(ctx, budget!(ctx.site, cap: 10).id)
    MishkaAutomation.cancel_run!(run, %{}, opts(ctx))
    {:ok, read} = Page.read(run.id, ctx.admin)
    assert Page.panel(read) == :stopped

    assert [%{state: :cancelled}] =
             Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(opts(ctx))
  end
end
