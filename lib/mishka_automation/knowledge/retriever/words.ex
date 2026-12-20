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
  so the GIN index of the site's partition answers it. Two queries, three when more pieces match
  than the arm answers: the first ranks the matches as narrow rows (the id and the scope); then,
  only when the best `limit` are not every match, one count of each scope over every match
  ("Looked in", `looked_in`), else they are counted from the ranked rows; the last reads those
  pieces through the same filter by their ids. The count is its own query because a window over
  the ranked rows carries each match's `tsvector` to the sort (#245): on a site of 200,000
  pieces it spilled to disk and took 45 to 65 ms of a question's 13,000 matches, where the
  count takes 18.
  """

  use MishkaAutomation.Knowledge.Retriever,
    key: "words",
    label: "Exact words",
    summary: "Finds the pieces that hold the question's words."

  require Ash.Query
  import Ash.Expr

  alias MishkaAutomation.Knowledge.{Language, Retriever}

  @scopes [:step, :run, :workflow, :project, :site, :personal]
  alias MishkaCmsCore.Runtime.Languages

  @impl true
  def retrieve(_base, %{tsquery: nil}, _options), do: {:ok, %{pieces: [], looked_in: nil}}

  def retrieve(base, question, %{limit: limit} = options) do
    matched = Ash.Query.filter(base, ^matched(configs(question, options), question.tsquery))

    with {:ok, ranked} <- ranked(matched, question.tsquery, limit),
         {:ok, looked_in} <- looked(matched, ranked, limit),
         {:ok, pieces} <- Retriever.in_order(base, Enum.map(ranked, & &1.id)) do
      {:ok, %{pieces: pieces, looked_in: looked_in}}
    end
  end

  # The best `limit` matches as narrow rows: their id and scope, by rank.
  defp ranked(matched, query, limit) do
    matched
    |> Ash.Query.select([:id, :scope], replace?: true)
    |> Ash.Query.sort(rank: {%{query: query}, :desc}, id: :asc)
    |> Ash.Query.limit(limit)
    |> Ash.read()
  end

  # The matches of each scope: counted from the ranked rows when they are every match, else by
  # one count of each scope over every match, in one query.
  defp looked(_matched, [], _limit), do: {:ok, nil}

  defp looked(_matched, ranked, limit) when length(ranked) < limit,
    do: {:ok, ranked |> Enum.frequencies_by(& &1.scope) |> Map.take(@scopes)}

  defp looked(matched, _ranked, _limit) do
    matched
    |> Ash.Query.unset([:select])
    |> Ash.aggregate(
      for(kind <- @scopes, do: {kind, :count, query: [filter: expr(scope == ^kind)]})
    )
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
