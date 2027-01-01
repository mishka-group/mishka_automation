# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Retriever.Words do
  @moduledoc """
  The core retriever `words`: full text over the pieces' weighted `tsvector` (the title A, the
  heading path B, the text D), ranked by `ts_rank_cd` times the square of its coverage, in two
  queries (and two `set_config` round trips around the first).

  **Coverage** is the part of the question's words a piece holds, each word once, as its config
  stems it and without its stop words (`"how long do I have to get my money back"` is `long`,
  `get`, `money`, `back` in `english`). The question's words are joined by OR, so a piece that
  holds one common word of four ("get", in a long article's title) still matches, but at a
  sixteenth of the rank a piece holding all four has. Each word is one lookup in the piece's
  `tsvector`, its query a constant of the plan; `ts_delete` over the question's words, tried
  first, copied every match's `tsvector` and cost a quarter of the query on 30,000 pieces. Each
  answered piece carries its coverage, 0 to 1, as its `:strength` metadata: how much of the
  question it answers by its words, which fusion weighs and the hit's score shows
  (`MishkaAutomation.Knowledge.Search`). `:found` is the same as two counts, `{held, asked}`.

  **The title** counts more than the text. The part of the question's words the title holds,
  0 to 1, is the piece's `:titled` metadata: the second query's rank is multiplied by one plus it, and
  fusion adds to it (`MishkaAutomation.Knowledge.Search.fuse/2`), so the note named "Rules for
  comments" comes before one that only says those words.

  The question's query text (`MishkaAutomation.Knowledge.Question`) is matched in each text
  search configuration the site's pieces are likely written in (the site's languages, the
  question's script, and `simple`), each as `search_config = c AND search @@ to_tsquery(c, q)`,
  so the GIN index of the site's partition answers it.

  **Two queries, the second ranks.** The first orders every match by the cheaper `ts_rank` times
  the square of its coverage and keeps four times the arm's limit as narrow rows (the id and the
  scope), each with the count of every scope over every match ("Looked in", `looked_in`). The
  second reads those candidates through the same filter by their ids, ranks them by
  `ts_rank_cd` times the square of their coverage and the title's part, and answers the arm's limit,
  best first. A
  site whose question matches fewer pieces than the candidates is ranked exactly as if every
  match were; on the `:scale` test's large site (13,000 matches of 200,000 pieces) the best 50
  were the same 50 in the same order for each of its 40 questions, from 100 candidates up.
  `ts_rank_cd` over every match was half of the first query's time.

  What else makes the first query fast on a site of 200,000 pieces (#248):

    * each config is a literal of the query (`MishkaAutomation.Knowledge.Language.configs/0` is
      a closed list), so `to_tsquery` is a constant of the plan; a config cast from a parameter
      is not, and the question was parsed again for every match, in the rank and in the recheck
      (a third of the query's time);
    * the rank is written per config (`CASE WHEN search_config = c THEN ts_rank(search, q_c)`),
      not in the piece's own config, for the same reason;
    * the counts are a window over every match (`count(*) FILTER (...) OVER ()`) and the order is
      `row_number() OVER (ORDER BY rank)`, so the rank is computed below both windows and no
      match's `tsvector` is carried into them: the count needs no query of its own (it took as
      long as the ranking), and the window does not spill to disk as the one #245 tried did;
    * it runs with nested loops priced out (`enable_nestloop`, for this query only, then put back
      as it was). The reader's filter joins each match to its memory and its item; Postgres
      prices a memory's matches by the average memory's, so it read the GIN index once for each
      memory the reader reads and looked each match's item up alone: 52,000 blocks for 13,000
      matches, against 12,000 with one GIN read and the memories and items hashed.
  """

  use MishkaAutomation.Knowledge.Retriever,
    key: "words",
    label: "Exact words",
    summary: "Finds the pieces that hold the question's words."

  require Ash.Query
  require Ash.Sort
  import Ash.Expr

  alias MishkaAutomation.Knowledge.Language
  alias MishkaCmsCore.Runtime.Languages

  @scopes [:step, :run, :workflow, :repository, :project, :site, :personal]
  @candidates 4

  @impl true
  def retrieve(_base, %{tsquery: nil}, _options), do: {:ok, %{pieces: [], looked_in: nil}}

  def retrieve(base, question, %{limit: limit} = options) do
    configs = configs(question, options)

    words = String.split(question.words)
    coverage = part(configs, words, :held)

    with {:ok, ranked} <-
           ranked(base, configs, question.tsquery, coverage, limit * @candidates),
         {:ok, pieces} <- best(base, configs, question.tsquery, words, ranked, limit) do
      {:ok, %{pieces: Enum.map(pieces, &measured/1), looked_in: looked(ranked)}}
    end
  end

  defp measured(%{calculations: %{held: held, asked: asked, titled: titled}} = piece) do
    asked = max(1, asked)

    piece
    |> Ash.Resource.put_metadata(:strength, held / asked)
    |> Ash.Resource.put_metadata(:titled, titled / asked)
    |> Ash.Resource.put_metadata(:found, {held, asked})
  end

  @doc """
  The text search configurations a question is matched in for `options.reader`'s site, or for the
  `languages` the options name: a search of every site names all its sites' languages.
  """
  @spec configs(map(), map()) :: [String.t()]
  def configs(question, %{reader: reader}),
    do: configs(question, %{languages: Languages.site(reader.site_id)})

  def configs(question, %{languages: languages}) do
    (Enum.map(languages, &Language.search_config/1) ++
       [Language.search_config(Language.of_script(question.text)), "simple"])
    |> Enum.uniq()
  end

  # The best `candidates` matches by `ts_rank` as narrow rows, each with every scope's matches:
  # the coverage is computed once a match, in the order, and read again for these pieces only.
  defp ranked(base, configs, query, coverage, candidates) do
    order =
      expr(
        fragment(
          "row_number() OVER (ORDER BY ? * power(?, 2) DESC, ?, ?)",
          ^rank(configs, query, :ts_rank),
          ^coverage,
          item_id,
          place
        )
      )

    hashed(fn ->
      base
      |> Ash.Query.filter(^matched(configs, query))
      |> Ash.Query.select([:id, :scope], replace?: true)
      |> Ash.Query.calculate(:looked, {:array, :integer}, expr(^looked_window()))
      |> Ash.Query.sort([{Ash.Sort.expr_sort(^order, :integer), :asc}])
      |> Ash.Query.limit(candidates)
      |> Ash.read()
    end)
  end

  # Runs `read` with nested loops priced out in search's transaction, then puts the setting back
  # as it was, so the arms after it plan as they would.
  defp hashed(read) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)

    %{rows: [[was, _off]]} =
      repo.query!(
        "SELECT current_setting('enable_nestloop'), set_config('enable_nestloop', 'off', true)"
      )

    result = read.()
    repo.query!("SELECT set_config('enable_nestloop', $1, true)", [was])
    result
  end

  # The best `limit` of the candidates by `ts_rank_cd` times the square of the coverage and the
  # title's part, read whole through `base` (so through the reader's filter once more), best first.
  defp best(_base, _configs, _query, _words, [], _limit), do: {:ok, []}

  defp best(base, configs, query, words, ranked, limit) do
    order =
      expr(
        ^rank(configs, query, :ts_rank_cd) *
          fragment("power(?, 2)", ^part(configs, words, :held)) *
          (1 + ^part(configs, words, :titled))
      )

    base
    |> Ash.Query.filter(id in ^Enum.map(ranked, & &1.id))
    |> Ash.Query.calculate(:held, :integer, count(configs, words, :held))
    |> Ash.Query.calculate(:titled, :integer, count(configs, words, :titled))
    |> Ash.Query.calculate(:asked, :integer, count(configs, words, :asked))
    |> Ash.Query.sort([{Ash.Sort.expr_sort(^order, :float), :desc}, item_id: :asc, place: :asc])
    |> Ash.Query.limit(limit)
    |> Ash.read()
  end

  # Every scope's matches, as each ranked row carries them.
  defp looked([]), do: nil
  defp looked([first | _rest]), do: @scopes |> Enum.zip(first.calculations.looked) |> Map.new()

  # The matches of each scope over every match: seven counts of one window of no order, which
  # Postgres counts in one pass.
  defp looked_window do
    expr(
      fragment(
        "ARRAY[count(*) FILTER (WHERE ? = 'step') OVER (), count(*) FILTER (WHERE ? = 'run') OVER (), count(*) FILTER (WHERE ? = 'workflow') OVER (), count(*) FILTER (WHERE ? = 'repository') OVER (), count(*) FILTER (WHERE ? = 'project') OVER (), count(*) FILTER (WHERE ? = 'site') OVER (), count(*) FILTER (WHERE ? = 'personal') OVER ()]",
        scope,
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

  # The part of the question's words the piece holds (`:held`) or its title does (`:titled`), 0 to 1.
  defp part(configs, words, what) do
    expr(
      fragment(
        "(?)::float8 / greatest(1, ?)",
        ^count(configs, words, what),
        ^count(configs, words, :asked)
      )
    )
  end

  defp count(configs, words, what) do
    Enum.reduce(configs, expr(0), fn config, acc ->
      expr(if search_config == ^config, do: ^counted_in(config, words, what), else: ^acc)
    end)
  end

  defp rank(configs, query, function) do
    Enum.reduce(configs, expr(0.0), fn config, acc ->
      expr(if search_config == ^config, do: ^ranked_in(config, query, function), else: ^acc)
    end)
  end

  for config <- Language.configs() do
    defp matched_in(unquote(config), query),
      do:
        expr(
          search_config == unquote(config) and
            fragment(unquote("? @@ to_tsquery('#{config}', ?)"), search, ^query)
        )

    defp ranked_in(unquote(config), query, :ts_rank),
      do: expr(fragment(unquote("ts_rank(?, to_tsquery('#{config}', ?), 32)"), search, ^query))

    defp ranked_in(unquote(config), query, :ts_rank_cd),
      do: expr(fragment(unquote("ts_rank_cd(?, to_tsquery('#{config}', ?), 32)"), search, ^query))

    # How many of the question's words, stemmed as the config does and without its stop words, the
    # piece holds (`:held`), its title does (`:titled`: the weight A of its `tsvector`), or there are
    # (`:asked`): one lookup a word, each word's query a constant of the plan.
    defp counted_in(unquote(config), words, :asked) do
      Enum.reduce(words, expr(0), fn word, asked ->
        expr(
          ^asked +
            fragment(
              unquote("(CASE WHEN numnode(to_tsquery('#{config}', ?)) > 0 THEN 1 ELSE 0 END)"),
              ^word
            )
        )
      end)
    end

    defp counted_in(unquote(config), words, :titled),
      do: counted_in(unquote(config), Enum.map(words, &(&1 <> ":A")), :held)

    defp counted_in(unquote(config), words, :held) do
      Enum.reduce(words, expr(0), fn word, held ->
        expr(
          ^held +
            fragment(
              unquote(
                "(CASE WHEN numnode(to_tsquery('#{config}', ?)) > 0 AND ? @@ to_tsquery('#{config}', ?) THEN 1 ELSE 0 END)"
              ),
              ^word,
              search,
              ^word
            )
        )
      end)
    end
  end
end
