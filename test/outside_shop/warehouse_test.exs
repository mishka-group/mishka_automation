# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop.WarehouseTest do
  @moduledoc """
  An extension's own reason to wait (#348) by the way the core's "a tool is off" takes: the shop's
  step cannot run while its warehouse is closed, so a workflow's starts wait and go on in order when it
  opens, with nothing of Automation changed for it.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Memory.{Fire, Stats, Triggers}
  alias MishkaAutomation.Run
  alias OutsideShop.Warehouse

  setup :automation_site

  setup ctx do
    :ok = plug_in(:step_types, Warehouse.Hooks.Steps)
    :ok = plug_in(:wait_reasons, Warehouse.Hooks.Reasons)
    on_exit(&Warehouse.reset/0)

    draft = %{
      "meta" => %{"name" => "Send orders"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "Send"}],
      "steps" => [
        %{"id" => "send", "group" => "g", "type" => "outside_shop.send", "name" => "Send"}
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft, name: "Send orders"}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    %{workflow: workflow}
  end

  defp order!(ctx, number) do
    run = start_run!(%{workflow_id: ctx.workflow.id, input: %{"order" => number}}, opts(ctx))
    drain()
    run
  end

  defp state(ctx, run), do: Ash.get!(Run, run.id, opts(ctx)).state

  test "starts wait while the warehouse is closed, and go on in order when it opens", ctx do
    assert ctx |> state(order!(ctx, 0)) == :succeeded

    Warehouse.close()
    orders = for number <- 1..3, do: order!(ctx, number)
    assert Enum.map(orders, &state(ctx, &1)) == [:held, :held, :held]
    assert Enum.flat_map(orders, &step_runs(&1, opts(ctx))) == []

    Warehouse.open()
    drain()
    assert Enum.map(orders, &state(ctx, &1)) == [:succeeded, :succeeded, :succeeded]
    ran = Enum.map(orders, &hd(step_runs(&1, opts(ctx))).inserted_at)
    assert ran == Enum.sort(ran, DateTime)
  end

  test "a memory workflow waits for nothing: its start is skipped with the reason", ctx do
    {:ok, _on} = MishkaCmsCore.Settings.put(MishkaAutomation.Memory.sites_key(), [ctx.site.id])

    workflow =
      ctx.workflow
      |> MishkaAutomation.update_workflow_settings!(%{run_mode: :memory}, opts(ctx))
      |> at_level!(4)
      |> MishkaAutomation.publish_workflow!(%{}, opts(ctx))
      |> at_level!(4)

    trigger =
      MishkaAutomation.add_trigger!(
        %{workflow_id: workflow.id, type: "webhook", settings: %{"verify" => "hmac_sha256"}},
        opts(ctx)
      )

    Warehouse.close()
    {:ok, entry} = Triggers.entry(trigger.id, ctx.site.id)
    assert {:refused, :workflow_waits} = Fire.fire(entry, "one", %{})
    :ok = Stats.flush_samples()
    assert [%{state: :skipped, error: note}] = Ash.read!(Run, opts(ctx))
    assert unmarked(note) == "It can't run now: the warehouse is closed."

    Warehouse.open()
    assert {:started, _key} = Fire.fire(entry, "two", %{})
  end
end

defmodule OutsideShop.Warehouse.ClosedContractTest do
  use MishkaAutomation.Test.PluginCase,
    kind: :wait_reasons,
    module: OutsideShop.Warehouse.Closed,
    async: true
end
