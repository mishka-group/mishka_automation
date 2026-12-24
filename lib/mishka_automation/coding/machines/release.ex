# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.Release do
  @moduledoc """
  A machine whose key stops gives back the tasks it holds (`MishkaAutomation.Coding.Tasks.release/1`),
  in the same transaction, so none of them waits for an agent that cannot call any more.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Coding.Tasks

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, machine ->
      Tasks.release(machine)
      {:ok, machine}
    end)
  end
end
