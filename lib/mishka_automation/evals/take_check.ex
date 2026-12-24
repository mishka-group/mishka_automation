# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.TakeCheck do
  @moduledoc """
  The change of `MishkaAutomation.EvalSuite :take_check` (#331): in the same transaction, the check a
  person took for a kind of problem is added to the examples made of the suite's runs, or it is noted
  that they want none (`MishkaAutomation.Evals.Proposals.take/3`). A check that is not installed, or
  cannot read its options, is refused as in a case a person writes.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Evals.Example.Expected
  alias MishkaAutomation.Evals.{Expectations, Proposals}

  @impl true
  def change(changeset, _opts, _context) do
    problem = Changeset.get_argument(changeset, :problem)
    check = Changeset.get_argument(changeset, :check)

    case fits(check) do
      :ok ->
        Changeset.after_action(changeset, fn _changeset, suite ->
          :ok = Proposals.take(suite, problem, check)
          {:ok, suite}
        end)

      {:error, :expect, sentence} ->
        Changeset.add_error(changeset, field: :check, message: sentence)
    end
  end

  defp fits(nil), do: :ok
  defp fits(check), do: Expectations.checked([Expected.load(check)])
end
