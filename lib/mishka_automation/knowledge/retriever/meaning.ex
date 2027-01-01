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
  reads the site's one partition of vectors. `path/3` says how it orders them. A small space is
  ordered by the plain distance, which no index is built on, so Postgres can only sort its rows
  exactly: the partition's HNSW index holds other sites' vectors too, and a scan of it ends after
  20,000 of those (`hnsw.max_scan_tuples`) with none of ours, when they are the closer ones. A
  large one is ordered by the expression its size's index is built on
  (`MishkaAutomation.KnowledgeVector.distance/1`), and is sorted exactly as well when the index
  answers too few. It reads as the system: the vectors' own policy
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
  centre is kept.

  A space of fewer than 20 vectors has no centre worth the name. Its background is 0, and the
  question first loses what any text has (`apart/2`): the mean of a few everyday sentences' vectors,
  embedded once a space on a node (`MishkaAutomation.Knowledge.Spaces.plain/1`), is taken out of the
  question's before the pieces are ranked by it. So on a model whose similarities start high a question
  nothing answers finds nothing, and where every note answers, each is found. When the sentences could
  not be embedded the question stays as it is, and more is found than answers.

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
  @gain 2.5
  @nothing_left 1.0e-6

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
         own = apart(vector, Spaces.plain(space)),
         path = path(space, reader, options[:widest] || :site),
         {:ok, ranked} <- found(path, base, room(space, reader), own, limit) do
      floor = SiteLimits.knowledge_meaning_floor(reader.site_id)
      background = background(vector, Spaces.centre(space))
      {:ok, %{pieces: strong(ranked, background, fn _piece -> floor end), looked_in: nil}}
    else
      nil -> {:ok, %{pieces: [], looked_in: nil}}
      {:error, error} -> {:error, error}
    end
  end

  defp strong(ranked, background, floor) do
    for {piece, similarity} <- ranked,
        strength = strength(similarity, background),
        strength >= floor.(piece),
        do: Ash.Resource.put_metadata(piece, :strength, strength)
  end

  @doc """
  The same over the live spaces of several sites, `spaces`, all of one model, for a master's search of
  every site (`MishkaAutomation.Knowledge.Search.Everywhere`): their vectors are one room, so a
  piece's closeness means the same whichever site it is of, and it is measured against the centre of
  them all. `base` reads every site's pieces as `master`, each with its `site_id`: a piece has to be as
  close as its own site asks. As many queries whatever the number of spaces.
  """
  @spec across(Ash.Query.t(), [map(), ...], [float()], map(), pos_integer()) ::
          {:ok, Retriever.answer()} | {:error, term()}
  def across(base, [space | _others] = spaces, vector, master, limit) do
    whole = %{space | embedded: Enum.sum_by(spaces, & &1.embedded)}
    own = apart(vector, Spaces.plain(whole))
    path = if large?(whole), do: :index, else: :exact

    with {:ok, ranked} <- found(path, base, room(spaces, master), own, limit) do
      background = background(vector, Spaces.centre(spaces))
      floor = &SiteLimits.knowledge_meaning_floor(&1.site_id)
      {:ok, %{pieces: strong(ranked, background, floor), looked_in: nil}}
    end
  end

  @doc """
  Whether a search of `space` as `reader` reads the HNSW index first (`:index`) or filters the
  pieces first and sorts them exactly (`:exact`): the index for a space of a size with one that
  holds more than `exact_up_to/0` vectors, read by a reader whose scopes reach the site's or a
  project's notes; else the exact sort, which a narrow scope or a small site answers in a few
  milliseconds with every match found. An index that answers too few pieces is followed by the
  exact sort, so either way a reader with enough pieces gets as many as were asked for.
  """
  @spec path(map(), Reader.t(), atom()) :: :index | :exact
  def path(space, reader, widest \\ :site) do
    if large?(space) and
         (not Reader.in_run?(reader) or widest in [:project, :site]),
       do: :index,
       else: :exact
  end

  defp large?(space),
    do: KnowledgeVector.indexed?(space.dimensions) and (space.embedded || 0) > @exact_up_to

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
  piece: 0 when none is kept (`MishkaAutomation.Knowledge.Spaces.centre/1`).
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

  @doc """
  The question's `vector` without what it shares with everyday text, `plain`
  (`MishkaAutomation.Knowledge.Spaces.plain/1`): as it is when none is kept, and when nothing would be
  left of it.

      iex> MishkaAutomation.Knowledge.Retriever.Meaning.apart([3.0, 4.0], [0.6, 0.0])
      [0.0, 0.8]
      iex> MishkaAutomation.Knowledge.Retriever.Meaning.apart([3.0, 4.0], nil)
      [3.0, 4.0]
      iex> MishkaAutomation.Knowledge.Retriever.Meaning.apart([0.0, 1.0], [0.0, 1.0])
      [0.0, 1.0]
  """
  @spec apart([float()], [float()] | nil) :: [float()]
  def apart(vector, nil), do: vector

  def apart(vector, plain) do
    own = vector |> Spaces.unit() |> Enum.zip_with(plain, &-/2)
    if Enum.any?(own, &(abs(&1) > @nothing_left)), do: own, else: vector
  end

  @doc "The most vectors a space has for its search to be an exact sort for every reader."
  @spec exact_up_to() :: pos_integer()
  def exact_up_to, do: @exact_up_to

  # What is ranked: the vectors of one site's space, or of several sites' spaces of one model.
  defp room(%{dimensions: dimensions} = space, %Reader{site_id: site_id}) do
    %{
      dimensions: dimensions,
      ef_search: SiteLimits.knowledge_ef_search(site_id),
      vectors:
        KnowledgeVector
        |> Ash.Query.for_read(:read, %{}, authorize?: false, tenant: site_id)
        |> Ash.Query.filter(
          site_id == ^site_id and space_id == ^space.id and dimensions == ^dimensions
        )
    }
  end

  defp room([%{dimensions: dimensions} | _others] = spaces, master) do
    ids = Enum.map(spaces, & &1.id)

    %{
      dimensions: dimensions,
      ef_search: SiteLimits.knowledge_ef_search(nil),
      vectors:
        KnowledgeVector
        |> Ash.Query.for_read(:master_read, %{}, authorize?: false, actor: master)
        |> Ash.Query.filter(space_id in ^ids and dimensions == ^dimensions)
    }
  end

  defp found(:exact, base, room, vector, limit), do: sorted(base, room, vector, limit)
  defp found(:index, base, room, vector, limit), do: indexed(base, room, vector, limit)

  # The pieces the reader may read whose vectors are the closest, sorted exactly: one query
  # with the reader's filter on each vector's piece, by a distance no index can answer.
  defp sorted(base, room, vector, limit) do
    ranked =
      room.vectors
      |> closest(:distance, vector)
      |> Ash.Query.filter(exists(piece, ^base.filter))
      |> Ash.Query.limit(limit)
      |> Ash.read()

    with {:ok, ranked} <- ranked,
         {:ok, pieces} <- Retriever.in_order(base, Enum.map(ranked, & &1.piece_id)),
         do: {:ok, similar(pieces, ranked, :distance)}
  end

  # The index's `ef_search` closest vectors of the site's space, then those pieces through the
  # reader's filter in that order. Fewer than `ef_search` means that the scan ended among other
  # sites' vectors, and fewer pieces than `limit` that the reader may not read the rest: both
  # leave out pieces that are there, so the exact sort answers instead.
  defp indexed(base, %{ef_search: ef_search} = room, vector, limit) do
    distance = KnowledgeVector.distance(room.dimensions)

    with {:ok, ranked} when length(ranked) == ef_search <-
           room.vectors
           |> closest(distance, vector)
           |> Ash.Query.limit(ef_search)
           |> Ash.read(),
         {:ok, pieces} when length(pieces) >= limit <-
           Retriever.in_order(base, Enum.map(ranked, & &1.piece_id)) do
      {:ok, pieces |> similar(ranked, distance) |> Enum.take(limit)}
    else
      {:ok, _too_few} -> sorted(base, room, vector, limit)
      {:error, error} -> {:error, error}
    end
  end

  # Each piece with its cosine similarity, from its vector's distance.
  defp similar(pieces, ranked, distance) do
    by_piece = Map.new(ranked, &{&1.piece_id, 1 - Map.fetch!(&1, distance)})
    Enum.map(pieces, &{&1, by_piece[&1.id]})
  end

  defp closest(vectors, distance, vector) do
    vectors
    |> Ash.Query.select([:id, :piece_id])
    |> Ash.Query.load([{distance, %{query: vector}}])
    |> Ash.Query.sort([{distance, {%{query: vector}, :asc}}, {:id, :asc}])
  end

  @doc """
  The vector of the question `text` in `space`, embedded with `purpose: :query` once a space and
  text on this node (`MishkaAutomation.Knowledge.Spaces.question/3`), so a memory system a plugin
  added is handed the same one the meaning arm ranks with; or `{:error, sentence}`, why there is
  none: a budget held the call, or the provider did not answer it. `who` is who and what it is
  for (`MishkaAutomation.Knowledge.Reader.who/1`), for its usage row. The first question of a small
  space on this node also embeds what the space is measured against, as pieces are embedded
  (`MishkaAutomation.Knowledge.Spaces.keep_plain/2`): one more call.
  """
  @spec vector(map(), String.t(), map()) :: {:ok, [float()]} | {:error, String.t()}
  def vector(space, text, who \\ %{}) do
    with {:ok, vector} <- Spaces.question(space, text, fn -> asked(space, text, who) end) do
      # Like a batch of pieces, it is no person's.
      Spaces.keep_plain(space, &embedded(space, &1, :document, %{}))
      {:ok, vector}
    end
  end

  defp asked(space, text, who) do
    with {:ok, [vector]} <- embedded(space, [text], :query, who), do: {:ok, vector}
  end

  defp embedded(space, texts, purpose, who) do
    with {:ok, embedder} <- Embedder.fetch(space.embedder),
         {:ok, %{vectors: vectors}} <-
           Embedder.embed(embedder, texts, purpose, space, nil, who) do
      {:ok, vectors}
    else
      :error -> {:error, gettext("Its embedder is not installed now.")}
      {:snooze, _seconds} -> {:error, gettext("The provider asked to slow down.")}
      {_held_or_failed, sentence} -> {:error, sentence}
    end
  end
end
