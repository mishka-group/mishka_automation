# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Retriever.Meaning do
  @moduledoc """
  The core retriever `meaning`: the pieces whose vectors in the site's live space
  (`MishkaAutomation.KnowledgeSpace`) are closest to the question's, by cosine distance. It is
  ready only for a site with a live space (`MishkaAutomation.Knowledge.Spaces.live/1`, kept in
  the node's memory), so a site with no embedder searches by words alone and says
  `mode: :words`.

  The question is embedded with `purpose: :query` once a space and text on this node
  (`MishkaAutomation.Knowledge.Spaces.question/3`); an embedder that fails at search time leaves
  this arm out of the answer, and search goes on with its words.

  Two queries, as the words arm. The first ranks the vectors of the live space as narrow rows,
  filtered by the reader's filter (`base`'s, moved onto each vector's piece: its memories, its
  tags, the run's scope ladder), so the filter runs before anything is ranked and a strict
  reader's best pieces are not emptied by a late filter. It names the site itself, so Postgres
  reads the site's one partition of vectors, and orders by the expression the size's HNSW index
  is built on (`MishkaAutomation.KnowledgeVector.distance/1`), so a large site may read the index
  and a small scope sorts its few rows exactly. It reads as the system: the vectors' own policy
  (who reads the piece) would join the pieces a second time, and the second query reads those
  pieces through `base`, as the reader under the pieces' own policies, so a piece the reader may
  not read is never answered (`search_leaks_test.exs`, hybrid mode).
  A piece not embedded yet has no vector and is left to the words arm.

  A caller that pins a space (`space:` in the options, `MishkaAutomation.Knowledge.Search`'s
  `:space`) is answered from that space instead: an eval of a space that builds beside the live
  one.
  """

  use MishkaAutomation.Knowledge.Retriever,
    key: "meaning",
    label: "Meaning",
    summary: "Finds the pieces closest in meaning to the question, through the site's embedder."

  require Ash.Query

  alias MishkaAutomation.Knowledge.{Embedder, Retriever, Spaces}
  alias MishkaAutomation.KnowledgeVector

  @impl true
  def ready?(site_id), do: match?(%{dimensions: size} when is_integer(size), Spaces.live(site_id))

  @impl true
  def retrieve(_base, %{tsquery: nil}, _options), do: {:ok, %{pieces: [], looked_in: nil}}

  def retrieve(base, question, %{limit: limit, reader: reader} = options) do
    with %{} = space <- options[:space] || Spaces.live(reader.site_id),
         {:ok, vector} <- vector(space, question.text),
         {:ok, ranked} <- ranked(base, space, vector, reader, limit),
         {:ok, pieces} <- Retriever.in_order(base, Enum.map(ranked, & &1.piece_id)) do
      {:ok, %{pieces: pieces, looked_in: nil}}
    else
      nil -> {:ok, %{pieces: [], looked_in: nil}}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  The vector of the question `text` in `space`, embedded with `purpose: :query` once a space and
  text on this node (`MishkaAutomation.Knowledge.Spaces.question/3`), so a memory system a plugin
  added is handed the same one the meaning arm ranks with.
  """
  @spec vector(map(), String.t()) :: {:ok, [float()]} | {:error, :not_embedded}
  def vector(space, text) do
    Spaces.question(space, text, fn ->
      with {:ok, embedder} <- Embedder.fetch(space.embedder),
           {:ok, %{vectors: [vector]}} <- Embedder.embed(embedder, [text], :query, space) do
        {:ok, vector}
      else
        _failed -> {:error, :not_embedded}
      end
    end)
  end

  defp ranked(base, space, vector, reader, limit) do
    distance = KnowledgeVector.distance(space.dimensions)

    KnowledgeVector
    |> Ash.Query.for_read(:read, %{}, authorize?: false, tenant: reader.site_id)
    |> Ash.Query.filter(
      site_id == ^reader.site_id and space_id == ^space.id and dimensions == ^space.dimensions
    )
    |> Ash.Query.filter(exists(piece, ^base.filter))
    |> Ash.Query.select([:id, :piece_id])
    |> Ash.Query.sort([{distance, {%{query: vector}, :asc}}, {:id, :asc}])
    |> Ash.Query.limit(limit)
    |> Ash.read()
  end
end
