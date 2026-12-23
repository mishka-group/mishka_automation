# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.LetWaitingBegin do
  @moduledoc """
  A workflow starts its runs again (turned on after a pause, or its connection works again, ADR
  0020): the starts that waited meanwhile begin at once, by its `:start_waiting` job
  (`MishkaAutomation.Triggers.Waiting`), not at the next sweep. One job, whether or not any waits.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Triggers.Waiting

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, workflow ->
      :ok = Waiting.queue(workflow, DateTime.utc_now())
      {:ok, workflow}
    end)
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
