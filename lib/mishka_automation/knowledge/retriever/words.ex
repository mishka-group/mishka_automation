# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Retriever.Words do
  @moduledoc """
  The core retriever `words`: full text over the pieces' weighted `tsvector` (the title A, the
  heading path B, the text D), ranked by `ts_rank_cd`, in one query.

  The question's query text (`MishkaAutomation.Knowledge.Question`) is matched in each text
  search configuration the site's pieces are likely written in (the site's languages, the
  question's script, and `simple`), each as `search_config = c AND search @@ to_tsquery(c, q)`,
  so the GIN index of the site's partition answers it. Two queries: the first ranks the matches
  as narrow rows (the id, and the matches of each scope, `looked_in`, counted by a window over
  every match before the best `limit` are taken); the second reads those pieces through the
  same filter by their ids. A window over the full rows buffers every matching text (it spilled
  to disk at 10,000 matches); over ids it scans the matches once.
  """

  use MishkaAutomation.Knowledge.Retriever,
    key: "words",
    label: "Exact words",
    summary: "Finds the pieces that hold the question's words."

  require Ash.Query
  import Ash.Expr

  alias MishkaAutomation.Knowledge.Language
  alias MishkaCmsCore.Runtime.Languages

  @impl true
  def retrieve(_base, %{tsquery: nil}, _options), do: {:ok, %{pieces: [], looked_in: nil}}

  def retrieve(base, question, %{limit: limit} = options) do
    matched = Ash.Query.filter(base, ^matched(configs(question, options), question.tsquery))

    with {:ok, ranked} <- ranked(matched, question.tsquery, limit),
         {:ok, pieces} <- read(base, ranked) do
      {:ok, %{pieces: pieces, looked_in: looked(ranked)}}
    end
  end

  # The best `limit` matches as narrow rows: their id, their rank, and the matches of each scope
  # among every match, counted by a window before the limit.
  defp ranked(matched, query, limit) do
    matched
    |> Ash.Query.select([:id], replace?: true)
    |> Ash.Query.load(looked: %{})
    |> Ash.Query.sort(rank: {%{query: query}, :desc}, id: :asc)
    |> Ash.Query.limit(limit)
    |> Ash.read()
  end

  defp looked([]), do: nil

  defp looked([%{looked: looked} | _rest]),
    do: Map.new(looked, fn {scope, count} -> {String.to_existing_atom(scope), count} end)

  defp read(_base, []), do: {:ok, []}

  defp read(base, ranked) do
    ids = Enum.map(ranked, & &1.id)

    case base |> Ash.Query.filter(id in ^ids) |> Ash.read() do
      {:ok, pieces} ->
        by_id = Map.new(pieces, &{&1.id, &1})
        {:ok, for(id <- ids, piece = by_id[id], piece != nil, do: piece)}

      {:error, error} ->
        {:error, error}
    end
  end

  @doc "The text search configurations a question is matched in for `options.reader`'s site."
  @spec configs(map(), map()) :: [String.t()]
  def configs(question, %{reader: reader}) do
    (Enum.map(Languages.site(reader.site_id), &Language.search_config/1) ++
       [Language.search_config(Language.of_script(question.text)), "simple"])
    |> Enum.uniq()
  end

  defp matched(configs, query) do
    Enum.reduce(configs, expr(false), fn config, acc ->
      expr(
        ^acc or
          (search_config == ^config and
             fragment("? @@ to_tsquery(?::text::regconfig, ?)", search, ^config, ^query))
      )
    end)
  end
end
