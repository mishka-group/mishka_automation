# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.Engine.NeedsRaceTest do
  @moduledoc """
  A tool is turned off and on while starts come in (#348). The sandbox is off, so each start, each
  switch and each look at what waits has a transaction on a connection of its own, as the servers of a
  site have. Whatever the order they land in, no start is lost, none runs twice, and none is left to
  wait for a tool that is on.
  """
  use ExUnit.Case, async: false

  import MishkaAutomation.Test.Engine
  import MishkaAutomation.Test.Factory
  import MishkaAutomation.Test.NeededTool, only: [draft: 2]
  import MishkaCmsCore.Test.Factory

  require Ash.Query

  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.{Project, Repo, Run, ToolChange, Tools, Workflow}
  alias MishkaAutomation.Triggers.Waiting
  alias MishkaAutomationWeb.Library.ToolChanges
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Notify.Notification
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.Installer

  @create "automation_test:project:create"
  @engine %{private: %{ash_oban?: true}}

  setup_all do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)

    on_exit(fn ->
      Repo.query!("DELETE FROM oban_jobs WHERE queue LIKE 'automation%'")
      Repo.query!("DELETE FROM user_permissions")
      Repo.query!("DELETE FROM permissions")
      Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    end)

    :ok
  end

  setup do
    u = "#{System.os_time(:microsecond)}#{System.unique_integer([:positive])}"
    site = create_site!(host: "needs#{u}.example.com", name: "Needs #{u}")

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: site.id,
        email: "needs#{u}@example.com"
      )

    on_exit(fn ->
      id = Ecto.UUID.dump!(site.id)
      Repo.query!("DELETE FROM oban_jobs WHERE queue LIKE 'automation%'")

      Repo.query!(
        "DELETE FROM user_permissions WHERE user_id IN (SELECT id FROM users WHERE site_id = $1)",
        [id]
      )

      Repo.query!("DELETE FROM users WHERE site_id = $1", [id])
      Repo.query!("DELETE FROM sites WHERE id = $1", [id])
    end)

    Installer.register!(MishkaAutomation.Test.Hooks.Tools, Operation.event())
    Settings.put("automation.triggers.per_minute", 1000, site_id: site.id)

    ctx = live_workflow(%{"type" => "manual"}, site: site, admin: admin)
    opts = [actor: admin, tenant: site.id]
    tool = Tools.of(@create, site.id)
    :ok = ToolChanges.policy(admin, site.id, tool, :ask, :alone, "Safe.")

    workflow =
      %{project_id: ctx.project.id, draft: draft(["make"], []), name: "Orders"}
      |> published_workflow!(opts)
      |> at_level!(4)
      |> Ash.Seed.update!(%{max_parallel_runs: 100})

    trigger =
      MishkaAutomation.add_trigger!(
        %{workflow_id: workflow.id, type: "webhook", settings: %{"verify" => "hmac_sha256"}},
        opts
      )

    %{site: site, admin: admin, tool: tool, workflow: workflow, trigger: trigger, opts: opts}
  end

  # Each of `funs` in a process of its own, at the same moment.
  defp together(funs),
    do: funs |> Enum.map(&Task.async/1) |> Task.await_many(:infinity)

  defp switch!(ctx, on?, why \\ "Because."),
    do: :ok = ToolChanges.switch(ctx.admin, ctx.site.id, ctx.tool, on?, why)

  defp order(ctx, number) do
    {:ok, signal} =
      MishkaAutomation.fire_trigger(
        ctx.trigger,
        %{payload: %{"order" => number}, event_id: "order-#{number}"},
        tenant: ctx.site.id,
        context: @engine
      )

    signal.outcome
  end

  defp states(ctx) do
    Run
    |> Ash.Query.filter(workflow_id == ^ctx.workflow.id)
    |> Ash.read!(ctx.opts)
    |> Enum.frequencies_by(&{&1.state, &1.held_for})
  end

  defp orders(ctx) do
    Project
    |> Ash.Query.filter(contains(name, "Order "))
    |> Ash.read!(ctx.opts)
    |> Enum.map(&(&1.name |> String.replace("Order ", "") |> String.to_integer()))
    |> Enum.sort()
  end

  defp waits_for(ctx),
    do: Ash.get!(Workflow, ctx.workflow.id, authorize?: false, tenant: ctx.site.id).waits_for

  # What every server does: the second look, seconds after, whatever landed between.
  defp settle(ctx) do
    drain()
    Needs.Wake.run()
    Waiting.sweep(ctx.site.id)
    drain()
  end

  test "off and on while starts come in: each runs once, and none is left waiting", ctx do
    starts = for server <- 0..3, do: fn -> for n <- 1..10, do: order(ctx, server * 10 + n) end
    switches = fn -> for on? <- [false, true, false, true], do: switch!(ctx, on?) end
    looks = fn -> for _look <- 1..6, do: Needs.Wake.run() end

    together([switches, looks | starts])
    settle(ctx)

    assert states(ctx) == %{{:succeeded, nil} => 40}
    assert orders(ctx) == Enum.to_list(1..40)
    assert waits_for(ctx) == []
  end

  test "many starts find it off at once: the owner hears once", ctx do
    switch!(ctx, false)
    starts = for server <- 0..5, do: fn -> for n <- 1..5, do: order(ctx, server * 5 + n) end

    assert [starts |> together() |> List.flatten() |> Enum.uniq()] == [[:queued]]
    assert states(ctx) == %{{:held, :needs} => 30}

    assert [_one] =
             Notification
             |> Ash.Query.filter(type == "automation:starts:needs")
             |> Ash.read!(authorize?: false, tenant: ctx.site.id)

    # Three servers hear at once that it is back.
    switch!(ctx, true)
    together(for _server <- 1..3, do: fn -> Needs.Wake.run() end)
    settle(ctx)

    assert states(ctx) == %{{:succeeded, nil} => 30}
    assert orders(ctx) == Enum.to_list(1..30)
  end

  test "two people switch it at once: what waits follows how it stands in the end", ctx do
    switch!(ctx, false)
    for number <- 1..5, do: order(ctx, number)

    together([
      fn -> switch!(ctx, true, "The first.") end,
      fn -> switch!(ctx, false, "The second.") end
    ])

    settle(ctx)

    ended = if Needs.missing(["tool:" <> @create], ctx.site.id) == %{}, do: :on, else: :off

    assert states(ctx) ==
             %{on: %{{:succeeded, nil} => 5}, off: %{{:held, :needs} => 5}}[ended]

    # Each left its line with its why, so a person sees both.
    why =
      ToolChange
      |> Ash.Query.filter(tool == ^@create and kind in [:off, :on])
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)
      |> Enum.map(& &1.reason)

    assert Enum.sort(why) == ["Because.", "The first.", "The second."]

    switch!(ctx, true)
    settle(ctx)
    assert states(ctx) == %{{:succeeded, nil} => 5}
    assert orders(ctx) == [1, 2, 3, 4, 5]
  end

  test "off while runs are at their steps: none fails, and each makes its order once", ctx do
    for number <- 1..10, do: order(ctx, number)
    together([fn -> drain() end, fn -> switch!(ctx, false) end])
    drain()

    states = states(ctx)
    assert Enum.sum(Map.values(states)) == 10
    assert Map.keys(states) -- [{:succeeded, nil}, {:waiting, nil}] == []

    switch!(ctx, true)
    settle(ctx)
    assert states(ctx) == %{{:succeeded, nil} => 10}
    assert orders(ctx) == Enum.to_list(1..10)
  end
end
