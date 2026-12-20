# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Retriever.Words do
  @moduledoc """
  The core retriever `words`: full text over the pieces' weighted `tsvector` (the title A, the
  heading path B, the text D), ranked by `ts_rank_cd` times the square of its coverage, in two
  queries.

  **Coverage** is the part of the question's words a piece holds, each word once, as its config
  stems it and without its stop words (`"how long do I have to get my money back"` is `long`,
  `get`, `money`, `back` in `english`). The question's words are joined by OR, so a piece that
  holds one common word of four ("get", in a long article's title) still matches, but at a
  sixteenth of the rank a piece holding all four has. Each word is one lookup in the piece's
  `tsvector`, its query a constant of the plan; `ts_delete` over the question's words, tried
  first, copied every match's `tsvector` and cost a quarter of the query on 30,000 pieces. Each
  answered piece carries its coverage, 0 to 1, as its `:strength` metadata: how much of the
  question it answers by its words, which fusion weighs and the hit's score shows
  (`MishkaAutomation.Knowledge.Search`).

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

    coverage = coverage(configs, String.split(question.words))

    with {:ok, ranked} <- ranked(base, configs, question.tsquery, coverage, limit),
         {:ok, pieces} <-
           base
           |> Ash.Query.calculate(:coverage, :float, expr(^coverage))
           |> Retriever.in_order(Enum.map(ranked, & &1.id)) do
      {:ok,
       %{
         pieces:
           Enum.map(
             pieces,
             &Ash.Resource.put_metadata(&1, :strength, &1.calculations.coverage)
           ),
         looked_in: looked(ranked)
       }}
    end
  end

  @doc "The text search configurations a question is matched in for `options.reader`'s site."
  @spec configs(map(), map()) :: [String.t()]
  def configs(question, %{reader: reader}) do
    (Enum.map(Languages.site(reader.site_id), &Language.search_config/1) ++
       [Language.search_config(Language.of_script(question.text)), "simple"])
    |> Enum.uniq()
  end

  # The best `limit` matches as narrow rows, each with every scope's matches: the coverage is
  # computed once a match, in the order, and read again for these pieces only.
  defp ranked(base, configs, query, coverage, limit) do
    order =
      expr(
        fragment(
          "row_number() OVER (ORDER BY ? * power(?, 2) DESC, ?)",
          ^rank(configs, query),
          ^coverage,
          id
        )
      )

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

  defp coverage(configs, words) do
    Enum.reduce(configs, expr(0.0), fn config, acc ->
      expr(if search_config == ^config, do: ^covered_in(config, words), else: ^acc)
    end)
  end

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

    # The part of the question's words (stemmed, no stop words) the piece holds, 0 to 1: one
    # lookup in the piece's `tsvector` a word, each word's query a constant of the plan, and a
    # stop word (an empty query) counted in neither part.
    defp covered_in(unquote(config), words) do
      {held, asked} =
        Enum.reduce(words, {expr(0), expr(0)}, fn word, {held, asked} ->
          {expr(
             ^held +
               fragment(
                 unquote(
                   "(CASE WHEN numnode(to_tsquery('#{config}', ?)) > 0 AND ? @@ to_tsquery('#{config}', ?) THEN 1 ELSE 0 END)"
                 ),
                 ^word,
                 search,
                 ^word
               )
           ),
           expr(
             ^asked +
               fragment(
                 unquote("(CASE WHEN numnode(to_tsquery('#{config}', ?)) > 0 THEN 1 ELSE 0 END)"),
                 ^word
               )
           )}
        end)

      expr(fragment("(?)::float8 / greatest(1, ?)", ^held, ^asked))
    end
  end
end
