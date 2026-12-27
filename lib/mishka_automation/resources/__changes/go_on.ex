# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.GoOn do
  @moduledoc """
  `MishkaAutomation.Run :go_on`: the turn of an answered run came. It runs again, and its time limit moves
  by the time it waited for its turn, which is nobody's work and nobody's answer.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(%{data: run} = changeset, _opts, _context) do
    Changeset.force_change_attributes(changeset, %{
      state: :running,
      turn_since: nil,
      deadline_at: later(run.deadline_at, run.turn_since)
    })
  end

  defp later(%DateTime{} = deadline, %DateTime{} = since),
    do:
      DateTime.add(deadline, DateTime.diff(DateTime.utc_now(), since, :microsecond), :microsecond)

  defp later(deadline, _since), do: deadline
end
