# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.OutsideClosed do
  @moduledoc """
  A closed wait for something outside its run queues the job that tells its step type
  (`MishkaAutomation.Wait :tell_outside`). It reads only the row that was written, so a bulk close
  stays one statement.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, wait ->
      if wait.purpose == :outside, do: AshOban.run_trigger(wait, :tell_outside)
      {:ok, wait}
    end)
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
