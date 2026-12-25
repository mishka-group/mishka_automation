# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.JudgeChanged do
  @moduledoc """
  Asks the suite "Checks and judges" to run when a site gets another judge (#333,
  `MishkaAutomation.ModelJob :set` and `:master_set` of the job `judge`): until the new one read the
  answers people marked, its word counts nowhere (`MishkaAutomation.Evals.Record`). A judge saved as it
  was asks nothing new: every answer it read keeps its verdict.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.AI.Judge
  alias MishkaAutomation.Evals
  alias MishkaAutomation.Evals.Record

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, row ->
      if row.job == Judge.job(), do: Evals.ask(Record.subject(), row.site_id, "judge")
      {:ok, row}
    end)
  end
end
