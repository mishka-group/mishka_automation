# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.EvalCaseList do
  @moduledoc """
  The read of a suite's Cases tab (`MishkaAutomation.EvalCase :of_suite`): its cases by name,
  kept to the ones that do not pass, pass, are held back or marked as wrong (`filter`), and to a word in their name
  or in what they ask (`search`), each with its newest result.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  @impl true
  def prepare(query, _opts, _context) do
    query
    |> kept(Ash.Query.get_argument(query, :filter))
    |> searched(Ash.Query.get_argument(query, :search))
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.load([:subject, last_result: [:state, :change, :verdicts]])
  end

  defp kept(query, :failing),
    do: Ash.Query.filter(query, is_nil(wrong_at) and last_result.state in [:fail, :unsteady])

  defp kept(query, :passing),
    do: Ash.Query.filter(query, is_nil(wrong_at) and last_result.state == :pass)

  defp kept(query, :held), do: Ash.Query.filter(query, held)
  defp kept(query, :wrong), do: Ash.Query.filter(query, not is_nil(wrong_at))
  defp kept(query, _all), do: query

  defp searched(query, word) when is_binary(word) and word != "" do
    like = "%" <> String.replace(word, ["\\", "%", "_"], &("\\" <> &1)) <> "%"

    Ash.Query.filter(
      query,
      ilike(name, ^like) or
        fragment(
          "EXISTS (SELECT 1 FROM jsonb_each_text(?) AS asked(name, value) WHERE asked.value ILIKE ?)",
          input,
          ^like
        )
    )
  end

  defp searched(query, _none), do: query
end
