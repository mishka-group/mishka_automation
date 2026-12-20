# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Retriever.Words do
  @moduledoc """
  The core retriever `words`: full text over the pieces' weighted `tsvector` (the title A, the
  heading path B, the text D), ranked by `ts_rank_cd`, in two queries.

  The question's query text (`MishkaAutomation.Knowledge.Question`) is matched in each text
  search configuration the site's pieces are likely written in (the site's languages, the
  question's script, and `simple`), each as `search_config = c AND search @@ to_tsquery(c, q)`,
  so the GIN index of the site's partition answers it. The first query ranks the matches as
  narrow rows (the id and the scope), each with the count of every scope over every match
  ("Looked in", `looked_in`); the second reads those pieces through the same filter by their ids.

  What makes the first query fast on a site of 200,000 pieces, where a question of common words
  matches 13,000 (#248):

    * each config is a literal of the query (`MishkaAutomation.Knowledge.Language.configs/0` is
      a closed list), so `to_tsquery` is a constant of the plan; a config cast from a parameter
      is not, and the question was parsed again for every match, in the rank and in the recheck
      (a third of the query's time);
    * the rank is written per config (`CASE WHEN search_config = c THEN ts_rank_cd(search, q_c)`),
      not in the piece's own config, for the same reason;
    * the counts are a window over every match (`count(*) FILTER (...) OVER ()`) and the order is
      `row_number() OVER (ORDER BY rank)`, so the rank is computed below both windows and no
      match's `tsvector` is carried into them: the count needs no query of its own (it took as
      long as the ranking), and the window does not spill to disk as the one #245 tried did.
  """

  use MishkaAutomation.Knowledge.Retriever,
    key: "words",
    label: "Exact words",
    summary: "Finds the pieces that hold the question's words."

  require Ash.Query
  require Ash.Sort
  import Ash.Expr

  alias MishkaAutomation.Knowledge.{Language, Retriever}
  alias MishkaCmsCore.Runtime.Languages

  @scopes [:step, :run, :workflow, :project, :site, :personal]

  @impl true
  def retrieve(_base, %{tsquery: nil}, _options), do: {:ok, %{pieces: [], looked_in: nil}}

  def retrieve(base, question, %{limit: limit} = options) do
    configs = configs(question, options)

    with {:ok, ranked} <- ranked(base, configs, question.tsquery, limit),
         {:ok, pieces} <- Retriever.in_order(base, Enum.map(ranked, & &1.id)) do
      {:ok, %{pieces: pieces, looked_in: looked(ranked)}}
    end
  end

  @doc "The text search configurations a question is matched in for `options.reader`'s site."
  @spec configs(map(), map()) :: [String.t()]
  def configs(question, %{reader: reader}) do
    (Enum.map(Languages.site(reader.site_id), &Language.search_config/1) ++
       [Language.search_config(Language.of_script(question.text)), "simple"])
    |> Enum.uniq()
  end

  # The best `limit` matches as narrow rows, each with every scope's matches.
  defp ranked(base, configs, query, limit) do
    order = expr(fragment("row_number() OVER (ORDER BY ? DESC, ?)", ^rank(configs, query), id))

    base
    |> Ash.Query.filter(^matched(configs, query))
    |> Ash.Query.select([:id, :scope], replace?: true)
    |> Ash.Query.calculate(:looked, {:array, :integer}, expr(^looked_window()))
    |> Ash.Query.sort([{Ash.Sort.expr_sort(^order, :integer), :asc}])
    |> Ash.Query.limit(limit)
    |> Ash.read()
  end

  # Every scope's matches, as each ranked row carries them.
  defp looked([]), do: nil
  defp looked([first | _rest]), do: @scopes |> Enum.zip(first.calculations.looked) |> Map.new()

  # The matches of each scope over every match: six counts of one window of no order, which
  # Postgres counts in one pass.
  defp looked_window do
    expr(
      fragment(
        "ARRAY[count(*) FILTER (WHERE ? = 'step') OVER (), count(*) FILTER (WHERE ? = 'run') OVER (), count(*) FILTER (WHERE ? = 'workflow') OVER (), count(*) FILTER (WHERE ? = 'project') OVER (), count(*) FILTER (WHERE ? = 'site') OVER (), count(*) FILTER (WHERE ? = 'personal') OVER ()]",
        scope,
        scope,
        scope,
        scope,
        scope,
        scope
      )
    )
  end

  defp matched(configs, query),
    do: Enum.reduce(configs, expr(false), &expr(^&2 or ^matched_in(&1, query)))

  defp rank(configs, query) do
    Enum.reduce(configs, expr(0.0), fn config, acc ->
      expr(if search_config == ^config, do: ^ranked_in(config, query), else: ^acc)
    end)
  end

  for config <- Language.configs() do
    defp matched_in(unquote(config), query),
      do:
        expr(
          search_config == unquote(config) and
            fragment(unquote("? @@ to_tsquery('#{config}', ?)"), search, ^query)
        )

    defp ranked_in(unquote(config), query),
      do: expr(fragment(unquote("ts_rank_cd(?, to_tsquery('#{config}', ?), 32)"), search, ^query))
  end
end
