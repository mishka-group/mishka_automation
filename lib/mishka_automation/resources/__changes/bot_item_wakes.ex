# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotItemWakes do
  @moduledoc """
  Queues the job that wakes a bot for a `MishkaAutomation.BotItem` that asks for it (`wake`), in the
  item's own transaction (its trigger `:begin`). One that does not ask waits. Every five minutes the
  trigger's scheduler finds an item whose job was lost, or that may begin only now.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn
      _changeset, %{wake: true} = item ->
        AshOban.run_trigger(item, :begin, tenant: item.site_id)
        {:ok, item}

      _changeset, item ->
        {:ok, item}
    end)
  end
end
