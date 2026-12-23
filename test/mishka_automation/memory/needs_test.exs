# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.NeedsTest do
  @moduledoc """
  A memory run has no row to wait in, so what its workflow can't run without (ADR 0055) skips the start
  and says the reason. The reason here is another extension's: the warehouse of `OutsideShop`.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Memory, Run}
  alias MishkaAutomation.Memory.{Fire, Stats, Triggers}
  alias OutsideShop.Warehouse

  setup :automation_site

  setup do
    :ok = plug_in(:step_types, Warehouse.Hooks.Steps)
    :ok = plug_in(:wait_reasons, Warehouse.Hooks.Reasons)
    on_exit(&Warehouse.reset/0)
  end

  test "a memory workflow waits for nothing: its start is skipped with the reason", ctx do
    {:ok, _on} = MishkaCmsCore.Settings.put(Memory.sites_key(), [ctx.site.id])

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
