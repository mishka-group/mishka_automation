# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Reopen do
  @moduledoc """
  With "Run the checks again" a coding task that failed waits for them once more. Any other keeps its
  state: an approval that is open, or a pull request that is, is not taken back by looking again.
  """

  use Ash.Resource.Change

  @impl true
  def change(%{data: %{state: :failed}} = changeset, _opts, _context),
    do:
      Ash.Changeset.force_change_attributes(changeset, %{
        state: :checking,
        stage: :checks,
        ended_at: nil
      })

  def change(changeset, _opts, _context), do: changeset
end
