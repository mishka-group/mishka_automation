# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.LogSourcesTest do
  @moduledoc """
  The sources a plugin adds to the Control room's log on `"automation:event:write"`
  (`MishkaAutomation.Run.LogSources`): the receipts' own by default, an extension's beside it, whose
  lines are its kinds and no longer "System"'s; a source that takes a run's name is dropped.
  """
  # The source is a plugin on a global event.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]

  require Ash.Query

  alias MishkaAutomation.Engine.Journal
  alias MishkaAutomation.{Events, RunEvent}
  alias MishkaAutomation.Run.{Log, LogSources}
  alias MishkaAutomation.Test.Hooks.LogSource

  doctest LogSources

  setup :automation_site

  defp kinds(ctx, source) do
    RunEvent
    |> Ash.Query.for_read(:log, %{source: source}, opts(ctx))
    |> Ash.read!()
    |> Enum.map(& &1.kind)
    |> Enum.sort()
  end

  test "an extension's kinds are its own source, and System's no more", ctx do
    step = %{
      "id" => "a",
      "group" => "g",
      "type" => "flow.log",
      "name" => "Say",
      "settings" => %{"message" => "Hi"}
    }

    draft = %{
      "meta" => %{"name" => "Logs"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [step]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    {:ok, _line} = Journal.write(run, "shop.refund", message: "Order 12 was refunded.")
    {:ok, _line} = Journal.write(run, "mail.sent", message: "The mail left.")

    assert LogSources.keys() == [:receipt]
    assert Log.source_of("shop.refund") == :system
    assert kinds(ctx, "system") == ["mail.sent", "shop.refund"]
    # A word that names no source keeps them all.
    assert kinds(ctx, "shop") == ["mail.sent", "shop.refund"]

    :ok = plug_in(Events.event_write(), LogSource)
    {keys, log} = with_log(fn -> LogSources.keys() end)
    assert keys == [:receipt, :shop]
    assert log =~ "dropped a source of the Control room's log"

    {shown, _log} =
      with_log(fn ->
        assert Log.source_of("shop.refund") == :shop
        assert LogSources.find(:shop) == %{key: :shop, label: "Shop", word: "Shop", icon: "bolt"}

        {kinds(ctx, "shop"), kinds(ctx, "system"), kinds(ctx, "shop,system"),
         kinds(ctx, "receipt")}
      end)

    assert shown == {["shop.refund"], ["mail.sent"], ["mail.sent", "shop.refund"], []}
  end
end
