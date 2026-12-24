# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.EvalSuiteList do
  @moduledoc """
  The read of the Evals page's table (`MishkaAutomation.EvalSuite :overview`, #329): the suites
  whose last run is under its bar or got worse first, then those a person made, those of the parts,
  in the order of #69, and the workflows', by name.
  One whose workflow is archived rests and is not among them (`rests?`).
  `view` keeps the ones under their bar (`:failing`), with examples a plugin ships (`:plugins`) or
  of a workflow (`:workflows`); `search` those with a word in their name, in what they prove or in
  the name of their part (`parts`, the parts that word names).

  A row brings its examples' count, its last finished run, the one that runs now, the bars of its
  last fourteen and what its examples wait for (`unready`): one query each, whatever the page holds.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  @row [
    :shown_name,
    :cases_count,
    :shipped_count,
    :shipped_by,
    :unready,
    :could_not,
    last_run: [:under_bar],
    current_run: [],
    recent_runs: []
  ]

  @impl true
  def prepare(query, _opts, _context) do
    query
    |> Ash.Query.filter(not rests?)
    |> kept(Ash.Query.get_argument(query, :view))
    |> searched(Ash.Query.get_argument(query, :search), Ash.Query.get_argument(query, :parts))
    |> Ash.Query.sort(place: :asc, shown_name: :asc, id: :asc)
    |> Ash.Query.load(@row)
  end

  @doc "`query` kept to one `view` of the page; every suite for `:parts` and nil."
  @spec kept(Ash.Query.t(), atom()) :: Ash.Query.t()
  def kept(query, :failing), do: Ash.Query.filter(query, last_run.under_bar == true)
  def kept(query, :plugins), do: Ash.Query.filter(query, exists(cases, origin == :plugin))
  def kept(query, :workflows), do: Ash.Query.filter(query, kind == :workflow)
  def kept(query, _all), do: query

  defp searched(query, word, parts) when is_binary(word) and word != "" do
    like = "%" <> String.replace(word, ["\\", "%", "_"], &("\\" <> &1)) <> "%"

    Ash.Query.filter(
      query,
      ilike(shown_name, ^like) or ilike(proves, ^like) or part in ^(parts || [])
    )
  end

  defp searched(query, _none, _parts), do: query
end
