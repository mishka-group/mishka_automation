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
  (`MishkaAutomation.Knowledge.Spaces.question/3`). Search asks for it before its arms run
  (`vector/3`) and hands it on as the option `:vector`, so no query's transaction waits for a
  provider; an embedder that fails, or that a budget holds, leaves this arm out of the answer,
  and search goes on with its words and says why.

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

  ## How close is close

  A cosine similarity alone says little: one model puts an unrelated piece at 0.55 and a good one
  at 0.72, another at 0.15 and 0.5. So each piece answered carries its **strength**, 0 to 1, as
  its `:strength` metadata: how much closer it is to the question than an average piece of the
  space, `(similarity - background) / (1 - background)`, times 2.5 and at most 1. The background
  is the question's similarity to the space's centre (`MishkaAutomation.Knowledge.Spaces.centre/1`),
  which is the mean of its similarities to every piece: one dot product, no query once the
  centre is kept. A space of fewer than 20 vectors has no centre, and its background is 0.

  A piece whose strength is below the site's "Closest a meaning hit must be"
  (`MishkaAutomation.Settings.SiteLimits.knowledge_meaning_floor/1`, 35% unless set) is not a
  hit: every piece has a nearest neighbour, and an arm that answers its 50 nearest whatever they
  are fills a search with noise. On the owner's Gemini space (#236) a note that answers the
  question is 0.8 to 1, a note on another topic 0.2 to 0.45.

  A caller that pins a space (`space:` in the options, `MishkaAutomation.Knowledge.Search`'s
  `:space`) is answered from that space instead: an eval of a space that builds beside the live
  one.
  """

  use MishkaAutomation.Knowledge.Retriever,
    key: "meaning",
    label: "Meaning",
    summary: "Finds the pieces closest in meaning to the question, through the site's embedder."

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  @exact_up_to 20_000
  @rounds 3
  @gain 2.5

  alias MishkaAutomation.Knowledge.{Embedder, Reader, Retriever, Spaces}
  alias MishkaAutomation.KnowledgeVector
  alias MishkaAutomation.Settings.SiteLimits

  @impl true
  def ready?(site_id), do: match?(%{dimensions: size} when is_integer(size), Spaces.live(site_id))

  @impl true
  def retrieve(_base, %{tsquery: nil}, _options), do: {:ok, %{pieces: [], looked_in: nil}}

  def retrieve(base, question, %{limit: limit, reader: reader} = options) do
    with %{} = space <- options[:space] || Spaces.live(reader.site_id),
         {:ok, vector} <- options[:vector] || vector(space, question.text, Reader.who(reader)),
         {:ok, ranked} <- found(base, space, vector, reader, limit, options[:widest] || :site) do
      background = background(vector, Spaces.centre(space))
      floor = SiteLimits.knowledge_meaning_floor(reader.site_id)

      pieces =
        for {piece, similarity} <- ranked,
            strength = strength(similarity, background),
            strength >= floor,
            do: Ash.Resource.put_metadata(piece, :strength, strength)

      {:ok, %{pieces: pieces, looked_in: nil}}
    else
      nil -> {:ok, %{pieces: [], looked_in: nil}}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  Whether a search of `space` as `reader` reads the HNSW index first (`:index`) or filters the
  pieces first and sorts them exactly (`:exact`): the index for a space of a size with one that
  holds more than `exact_up_to/0` vectors, read by a reader whose scopes reach the site's or a
  project's notes; else the exact sort, which a narrow scope or a small site answers in a few
  milliseconds with every match found.
  """
  @spec path(map(), Reader.t(), atom()) :: :index | :exact
  def path(space, reader, widest \\ :site) do
    if KnowledgeVector.indexed?(space.dimensions) and (space.embedded || 0) > @exact_up_to and
         (not Reader.in_run?(reader) or widest in [:project, :site]),
       do: :index,
       else: :exact
  end

  @doc """
  The strength of a piece at cosine `similarity` to a question whose similarity to an average
  piece is `background` (see the moduledoc), 0 to 1.

      iex> MishkaAutomation.Knowledge.Retriever.Meaning.strength(0.724, 0.558)
      0.939
      iex> MishkaAutomation.Knowledge.Retriever.Meaning.strength(0.61, 0.558)
      0.294
      iex> MishkaAutomation.Knowledge.Retriever.Meaning.strength(0.5, 0.558)
      0.0
  """
  @spec strength(number(), number()) :: float()
  def strength(similarity, background) when background < 1,
    do:
      ((similarity - background) / (1 - background) * @gain)
      |> max(0.0)
      |> min(1.0)
      |> Float.round(3)

  def strength(_similarity, _background), do: 0.0

  @doc """
  The similarity of a question's `vector` to the space's `centre`, its similarity to an average
  piece: 0 when the space has no centre (`MishkaAutomation.Knowledge.Spaces.centre/1`).
  """
  @spec background([float()], [float()] | nil) :: float()
  def background(_vector, nil), do: 0.0

  def background(vector, centre) do
    {dot, norm} =
      vector
      |> Enum.zip(centre)
      |> Enum.reduce({0.0, 0.0}, fn {q, c}, {dot, norm} -> {dot + q * c, norm + q * q} end)

    if norm > 0, do: dot / :math.sqrt(norm), else: 0.0
  end

  @doc "The most vectors a space has for its search to be an exact sort for every reader."
  @spec exact_up_to() :: pos_integer()
  def exact_up_to, do: @exact_up_to

  defp found(base, space, vector, reader, limit, widest) do
    case path(space, reader, widest) do
      :exact ->
        with {:ok, ranked} <- base |> filtered(space, vector, reader, limit) |> Ash.read(),
             {:ok, pieces} <- Retriever.in_order(base, Enum.map(ranked, & &1.piece_id)),
             do: {:ok, similar(pieces, ranked, space)}

      :index ->
        indexed(base, space, vector, reader, limit, {[], 0}, @rounds)
    end
  end

  # The pieces the reader may read whose vectors are the closest, sorted exactly: one query
  # with the reader's filter on each vector's piece.
  defp filtered(base, space, vector, reader, limit) do
    space
    |> vectors(vector, reader)
    |> Ash.Query.filter(exists(piece, ^base.filter))
    |> Ash.Query.limit(limit)
  end

  # The index's closest vectors of the site's space, then those pieces through the reader's
  # filter in that order; while the filter leaves fewer than `limit` and the index had more, the
  # next ones, three rounds at most.
  defp indexed(_base, _space, _vector, _reader, limit, {kept, _offset}, 0),
    do: {:ok, Enum.take(kept, limit)}

  defp indexed(base, space, vector, reader, limit, {kept, offset}, left) do
    ef_search = SiteLimits.knowledge_ef_search(reader.site_id)

    with {:ok, ranked} <- scanned(space, vector, reader, ef_search, offset),
         {:ok, pieces} <- Retriever.in_order(base, Enum.map(ranked, & &1.piece_id)) do
      found = kept ++ similar(pieces, ranked, space)

      case length(found) < limit and length(ranked) == ef_search do
        true -> indexed(base, space, vector, reader, limit, {found, offset + ef_search}, left - 1)
        false -> {:ok, Enum.take(found, limit)}
      end
    end
  end

  # Each piece with its cosine similarity, from its vector's distance.
  defp similar(pieces, ranked, space) do
    distance = KnowledgeVector.distance(space.dimensions)
    by_piece = Map.new(ranked, &{&1.piece_id, 1 - Map.fetch!(&1, distance)})
    Enum.map(pieces, &{&1, by_piece[&1.id]})
  end

  defp vectors(space, vector, reader) do
    distance = KnowledgeVector.distance(space.dimensions)

    KnowledgeVector
    |> Ash.Query.for_read(:read, %{}, authorize?: false, tenant: reader.site_id)
    |> Ash.Query.filter(
      site_id == ^reader.site_id and space_id == ^space.id and dimensions == ^space.dimensions
    )
    |> Ash.Query.select([:id, :piece_id])
    |> Ash.Query.load([{distance, %{query: vector}}])
    |> Ash.Query.sort([{distance, {%{query: vector}, :asc}}, {:id, :asc}])
  end

  # One read of the index, in search's transaction (`MishkaAutomation.Knowledge.Retriever.planned/2`):
  # `ef_search` candidates past `offset`; a later round asks the index for as many more.
  defp scanned(space, vector, reader, ef_search, offset) do
    if offset > 0,
      do:
        Application.fetch_env!(:mishka_cms_core, :repo).query!(
          "SELECT set_config('hnsw.ef_search', $1, true)",
          [Integer.to_string(min(ef_search + offset, 1000))]
        )

    space
    |> vectors(vector, reader)
    |> Ash.Query.offset(offset)
    |> Ash.Query.limit(ef_search)
    |> Ash.read()
  end

  @doc """
  The vector of the question `text` in `space`, embedded with `purpose: :query` once a space and
  text on this node (`MishkaAutomation.Knowledge.Spaces.question/3`), so a memory system a plugin
  added is handed the same one the meaning arm ranks with; or `{:error, sentence}`, why there is
  none: a budget held the call, or the provider did not answer it. `who` is who and what it is
  for (`MishkaAutomation.Knowledge.Reader.who/1`), for its usage row.
  """
  @spec vector(map(), String.t(), map()) :: {:ok, [float()]} | {:error, String.t()}
  def vector(space, text, who \\ %{}) do
    Spaces.question(space, text, fn ->
      with {:ok, embedder} <- Embedder.fetch(space.embedder),
           {:ok, %{vectors: [vector]}} <-
             Embedder.embed(embedder, [text], :query, space, nil, who) do
        {:ok, vector}
      else
        :error -> {:error, gettext("Its embedder is not installed now.")}
        {:snooze, _seconds} -> {:error, gettext("The provider asked to slow down.")}
        {_held_or_failed, sentence} -> {:error, sentence}
      end
    end)
  end
end
