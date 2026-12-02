# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.JournalCancelled do
  @moduledoc """
  `MishkaAutomation.Run :cancel`: once the run is stopped, its journal says so, with the person's
  reason when they gave one (`MishkaAutomation.Engine.Lines.run_cancelled/1`).
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, run ->
      :ok = MishkaAutomation.Engine.Lines.run_cancelled(run)
      {:ok, run}
    end)
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
