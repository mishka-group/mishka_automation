# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Search do
  @moduledoc """
  The one door of search, `MishkaAutomation.Knowledge.search/3`: the page, a step, the MCP hub
  and Lua all call it, so one place holds the rules, the log and the telemetry. It needs no AI
  key: with no embedder it runs the `words` arm alone and says `mode: :words`; with one, `:hybrid`.

  1. **The reader** (`MishkaAutomation.Knowledge.Reader`): the person, one site, what a run adds,
     and the memories they may read.
  2. **The filter, before ranking**: a query on `MishkaAutomation.KnowledgePiece` as the reader,
     so the piece's own read policy (`MishkaAutomation.Resources.Checks.KnowledgeReach`: the
     memory's readers and the scope) runs in the database as SQL; the memories the reader may
     read, or the ones the caller picked among them (`:memories`); only the pieces of a fresh
     item (`MishkaAutomation.KnowledgeItem`), so a piece a note's old, archived or held state
     left behind, or one cut from an older text while the new one waits, is never found; for a
     reader of a run, the scopes from its step out to `:widest` (`:site` unless named); and a linked record's reach
     tags overlapping the reader's. Every retriever reads through it.
  3. **The arms** (`MishkaAutomation.Knowledge.Retriever`, `"knowledge:retrievers"`): each ready
     one answers its best 50 pieces: `words` always, `meaning` when the site has a live
     embedding space (`MishkaAutomation.Knowledge.Retriever.Meaning`). An arm that fails (an
     embedder that cannot answer the question) is left out, and the others answer.
  4. **Fusion and narrow first**: reciprocal rank fusion (`k = 60`): a piece scores
     `1 / (60 + place)` in each arm, plus a small bonus for a narrower scope
     (`scope_bonus/1`), so a step's own notes come before the site's when they are as good.
     `share` is each arm's part of the score.
  5. **Hits**: the pieces of one item fold into one hit, its best passages with it, and each hit
     carries its citation: the title, the source, the note and its version or the address (and
     a linked record's `record_id`), the piece's place and the passage.
  6. **Verify**: the hits of linked records are read again through their source's own read
     action as the reader, one read per source (`MishkaAutomation.Knowledge.Source.allowed/3`),
     and a hit that read does not answer is dropped and counted on
     `[:mishka_cms, :automation_knowledge, :hit, :refused]`. While that leaves fewer than
     `:limit`, the next hits refill the answer, three rounds at most. A run's refused hits are
     written as "Not allowed" reads (`KnowledgeRead`, `outcome: :not_allowed`, no title).

  ## Options

    * `:limit`, the hits answered: 8 unless named, at most 50;
    * `:widest`, the widest scope a reader of a run reads: `:site` (default), `:project`,
      `:workflow`, `:run` or `:step`;
    * `:memories`, the memory ids to search among the ones the reader may read;
    * `:arms`, the keys of the retrievers to run (every ready one unless named), so an eval
      compares `["words"]` with the hybrid answer (`MishkaAutomation.Knowledge.Eval`);
    * `:space`, the embedding space the `meaning` arm reads instead of the site's live one (a
      `MishkaAutomation.KnowledgeSpace` with its size): an eval of a space that builds beside the
      live one before it may go live;
    * `:log`, `false` to keep no row of the search: no `KnowledgeSearch`, no note's finds of the
      day and no run's reads, so an eval's questions never count as searches people made.

  ## Events

    * `"knowledge:search:before"`: a plugin is handed `%{question, reader, options, refuse: nil}`
      and may answer another `question`, lower `options.limit`, or a sentence in `refuse`; a
      search a plugin could not judge still runs.
    * `"knowledge:search:after"`: handed `%{hits, reader, question}`, a plugin may drop or
      annotate a hit. A hit it adds is read again through the reader's filter, by its
      `cite.piece_id`, and dropped when the reader may not read it.

  ## Queries and telemetry

  A page's search makes **five** queries once its reader is made (one more to make it): the
  words arm's two (the ranked ids with their "Looked in" counts, then those pieces), the hits'
  items, the log row (`MishkaAutomation.KnowledgeSearch`) and one upsert of the notes' finds of
  the day (`MishkaAutomation.KnowledgeNoteDay`); a run's search adds one insert of what the step
  read (`MishkaAutomation.KnowledgeRead`), six. A question with no word makes none. Whether the
  site has a live embedding space is kept in the node's memory
  (`MishkaAutomation.Knowledge.Spaces`), so a site with none makes no more. With one, the
  `meaning` arm adds two (the ranked vector ids, then those pieces), **seven**, and the
  question's vector is asked of the embedder once a space and text on the node (one more read,
  of its connection, when it is asked). `search_test.exs` and `hybrid_test.exs` hold the counts;
  `search_bench_test.exs` the speed, under 50 ms on 10,000 pieces, in both modes. A search
  whose hits hold linked records adds one read per source and round (`linked_test.exs`).

  Span `[:mishka_cms, :automation_knowledge, :search]`: start metadata `site_id`, `caller`; stop
  measurements `hits`, `arms`, `dropped` and metadata `mode`. Never the question.
  """

  require Ash.Query
  import Ash.Expr

  alias MishkaAutomation.Events
  alias MishkaAutomation.Knowledge.{Question, Reader, Retriever, Source}

  alias MishkaAutomation.{
    KnowledgeItem,
    KnowledgeNoteDay,
    KnowledgePiece,
    KnowledgeRead,
    KnowledgeSearch,
    Plugins
  }

  alias MishkaInstaller.Event.Hook

  @span [:mishka_cms, :automation_knowledge, :search]
  @arm_limit 50
  @k 60
  @ladder [:step, :run, :workflow, :project, :site]
  @depth %{step: 4, run: 3, workflow: 2, personal: 2, project: 1, site: 0}
  @passage 300
  @rounds 3

  @typedoc "One hit: an item, its best passages and its citation."
  @type hit :: %{
          item_id: String.t(),
          note_id: String.t() | nil,
          record_id: String.t() | nil,
          title: String.t() | nil,
          source: String.t(),
          scope: atom(),
          score: float(),
          share: %{meaning: float(), words: float()},
          heading_path: [String.t()],
          passages: [String.t()],
          cite: map()
        }

  @typedoc "What a search answers."
  @type result :: %{
          mode: :words | :hybrid,
          hits: [hit()],
          looked_in: %{atom() => non_neg_integer()},
          arms: [String.t()],
          dropped: non_neg_integer(),
          search_id: String.t() | nil
        }

  @doc "The span of one search."
  @spec span_event() :: [atom()]
  def span_event, do: @span

  @doc "The event a plugin rewrites or refuses a search on."
  @spec before_event() :: String.t()
  def before_event, do: Events.knowledge_search_before()

  @doc "The event a plugin drops or annotates hits on."
  @spec after_event() :: String.t()
  def after_event, do: Events.knowledge_search_after()

  @doc """
  The bonus a piece of `scope` gets on top of its fused score: 0.0002 for each step it is
  narrower than the site.

      iex> MishkaAutomation.Knowledge.Search.scope_bonus(:step)
      0.0008
      iex> MishkaAutomation.Knowledge.Search.scope_bonus(:site)
      0.0
  """
  @spec scope_bonus(atom()) :: float()
  def scope_bonus(scope), do: Map.get(@depth, scope, 0) * 0.0002

  @doc "Searches `question` as `reader` (see the moduledoc)."
  @spec run(String.t(), Reader.t(), keyword()) :: {:ok, result()} | {:error, String.t()}
  def run(question, %Reader{} = reader, opts \\ []) do
    start = %{site_id: reader.site_id, caller: reader.caller}

    :telemetry.span(@span, start, fn ->
      result = question |> asked(reader, opts) |> answered(reader)

      case result do
        {:ok, found} ->
          {result, %{hits: length(found.hits), arms: length(found.arms), dropped: found.dropped},
           Map.put(start, :mode, found.mode)}

        {:error, _sentence} ->
          {result, %{hits: 0, arms: 0, dropped: 0}, Map.put(start, :mode, :refused)}
      end
    end)
  end

  defp asked(question, reader, opts) do
    options = options(opts, reader)

    data = %{question: to_string(question), reader: reader, options: options, refuse: nil}

    case Hook.call(before_event(), data) do
      %{refuse: refuse} when is_binary(refuse) and refuse != "" ->
        {:error, refuse}

      %{question: question, options: answered} when is_binary(question) ->
        {:ok, Question.new(question),
         %{options | limit: min(answered[:limit] || options.limit, options.limit)}}

      _cannot ->
        {:ok, Question.new(question), options}
    end
  end

  defp options(opts, reader) do
    widest = if opts[:widest] in @ladder, do: opts[:widest], else: :site
    memories = opts[:memories]

    %{
      limit: opts |> Keyword.get(:limit, 8) |> max(1) |> min(@arm_limit),
      widest: widest,
      arms: if(is_list(opts[:arms]), do: opts[:arms]),
      space: opts[:space],
      log?: Keyword.get(opts, :log, true) != false,
      memory_ids:
        if(is_list(memories),
          do: Enum.filter(memories, &(&1 in reader.memory_ids)),
          else: reader.memory_ids
        )
    }
  end

  defp answered({:error, sentence}, _reader), do: {:error, sentence}

  defp answered({:ok, %Question{tsquery: nil}, _options}, _reader),
    do:
      {:ok,
       %{mode: :words, hits: [], looked_in: looked(nil), arms: [], dropped: 0, search_id: nil}}

  defp answered({:ok, question, options}, reader) do
    started = System.monotonic_time()
    base = base(reader, options)

    arms =
      for retriever <- Plugins.all(:knowledge_retrievers),
          key = Plugins.key(retriever),
          is_nil(options.arms) or key in options.arms,
          ready?(retriever, key, reader, options.space),
          {:ok, answer} <- [
            retriever.retrieve(base, question, %{
              limit: @arm_limit,
              reader: reader,
              space: options.space
            })
          ],
          do: {key, answer}

    {hits, refused} = arms |> fuse() |> hits(reader, options.limit)
    {hits, dropped, refused} = plugged(hits, reader, question, base, refused)
    looked_in = arms |> Enum.find_value(fn {_key, answer} -> answer.looked_in end) |> looked()
    keys = Enum.map(arms, &elem(&1, 0))
    mode = if keys -- ["words"] == [], do: :words, else: :hybrid

    search =
      if options.log?,
        do:
          logged(reader, question, %{
            mode: mode,
            hits: hits,
            arms: keys,
            dropped: dropped,
            looked_in: looked_in,
            ms: System.convert_time_unit(System.monotonic_time() - started, :native, :millisecond)
          })

    if options.log?, do: found(reader, hits, refused, search)

    {:ok,
     %{
       mode: mode,
       hits: hits,
       looked_in: looked_in,
       arms: keys,
       dropped: dropped,
       search_id: search && search.id
     }}
  end

  # A pinned space makes the meaning arm ready when it has its size; every other arm, and the
  # meaning arm with no pinned space, answers its own `ready?/1`.
  defp ready?(_retriever, "meaning", _reader, %{dimensions: size}) when is_integer(size), do: true
  defp ready?(retriever, _key, reader, _space), do: Retriever.ready?(retriever, reader.site_id)

  @doc """
  The reader's filter as a query on the pieces, before any arm matches or ranks (see the
  moduledoc): what every retriever reads through.
  """
  @spec base(Reader.t(), map()) :: Ash.Query.t()
  def base(reader, options) do
    KnowledgePiece
    |> Ash.Query.for_read(:read, %{}, actor: reader.actor, tenant: reader.site_id)
    |> Ash.Query.filter(memory_id in ^options.memory_ids)
    |> Ash.Query.filter(item.state == :fresh)
    |> Ash.Query.filter(
      fragment("cardinality(?) = 0", reach) or fragment("? && ?::text[]", reach, ^reader.tags)
    )
    |> ladder(reader, options.widest)
    |> Ash.Query.select([
      :id,
      :item_id,
      :memory_id,
      :place,
      :text,
      :title,
      :heading_path,
      :overlap,
      :scope
    ])
  end

  defp ladder(query, reader, widest) do
    case Reader.in_run?(reader) do
      false -> query
      true -> Ash.Query.filter(query, ^rungs(reader, widest))
    end
  end

  defp rungs(reader, widest) do
    allowed = Enum.take(@ladder, Enum.find_index(@ladder, &(&1 == widest)) + 1)

    @ladder
    |> Enum.filter(&(&1 in allowed))
    |> Enum.map(&rung(&1, reader))
    |> Enum.reject(&is_nil/1)
    |> Enum.reduce(expr(scope == :personal), fn rung, acc -> expr(^acc or ^rung) end)
  end

  defp rung(:step, %{run_id: run, step_id: step}) when is_binary(run) and is_binary(step),
    do: expr(scope == :step and run_id == ^run and step_id == ^step)

  defp rung(:run, %{run_id: run}) when is_binary(run), do: expr(scope == :run and run_id == ^run)

  defp rung(:workflow, %{workflow_id: workflow}) when is_binary(workflow),
    do: expr(scope == :workflow and workflow_id == ^workflow)

  defp rung(:project, %{project_id: project}) when is_binary(project),
    do: expr(scope == :project and project_id == ^project)

  defp rung(:site, _reader), do: expr(scope == :site)
  defp rung(_scope, _reader), do: nil

  @doc """
  Reciprocal rank fusion (`k = 60`) of `arms`, a list of `{key, %{pieces: pieces}}` in each
  arm's order: each piece scores `1 / (60 + place)` in each arm that found it, plus its scope's
  bonus (`scope_bonus/1`), and answers `{piece, score, share}` best first, `share` being the
  `words` arm's part of the score and every other arm's (`meaning`), each from 0 to 1. A tie is
  ranked by the piece's id.
  """
  @spec fuse([{String.t(), %{pieces: [map()]}}]) :: [{map(), float(), map()}]
  def fuse(arms) do
    arms
    |> Enum.flat_map(fn {key, %{pieces: pieces}} ->
      pieces
      |> Enum.with_index(1)
      |> Enum.map(fn {piece, place} -> {piece, key, 1 / (@k + place)} end)
    end)
    |> Enum.group_by(fn {piece, _key, _score} -> piece.id end)
    |> Enum.map(fn {_id, [{piece, _key, _score} | _rest] = parts} ->
      arms =
        Enum.reduce(parts, %{}, fn {_piece, key, score}, acc ->
          Map.update(acc, key, score, &(&1 + score))
        end)

      fused = arms |> Map.values() |> Enum.sum()
      {piece, fused + scope_bonus(piece.scope), share(arms, fused)}
    end)
    |> Enum.sort_by(fn {piece, score, _share} -> {-score, piece.id} end)
  end

  defp share(arms, fused) do
    %{
      words: Float.round(Map.get(arms, "words", 0.0) / fused, 3),
      meaning: Float.round((fused - Map.get(arms, "words", 0.0)) / fused, 3)
    }
  end

  # The pieces of one item folded into one hit, in the order of their best piece; a linked
  # record's hit is kept only when its source's read, as the reader, still answers it, and the
  # next best ones refill the answer, for at most three rounds.
  defp hits([], _reader, _limit), do: {[], []}

  defp hits(scored, reader, limit) do
    scored
    |> Enum.group_by(fn {piece, _score, _share} -> piece.item_id end)
    |> Enum.map(fn {item_id, [{best, score, share} | _rest] = pieces} ->
      {item_id, best, score, share, pieces}
    end)
    |> Enum.sort_by(fn {_item_id, best, score, _share, _pieces} -> {-score, best.id} end)
    |> rounds(reader, limit, {[], []}, @rounds)
  end

  defp rounds(_folded, _reader, _limit, {kept, refused}, 0), do: {kept, refused}
  defp rounds([], _reader, _limit, {kept, refused}, _left), do: {kept, refused}

  defp rounds(folded, reader, limit, {kept, refused}, left) do
    {window, rest} = Enum.split(folded, limit - length(kept))
    {allowed, dropped} = window |> built(reader) |> Source.allowed(reader)
    found = {kept ++ allowed, refused ++ dropped}

    case length(elem(found, 0)) < limit and dropped != [] do
      true -> rounds(rest, reader, limit, found, left - 1)
      false -> found
    end
  end

  defp built(folded, reader) do
    items = items(reader, Enum.map(folded, &elem(&1, 0)))

    for {item_id, best, score, share, pieces} <- folded, item = items[item_id], item != nil do
      %{
        record_id: item.record_id,
        item_id: item_id,
        note_id: item.note_id,
        title: item.title || best.title,
        source: item.source,
        scope: best.scope,
        score: Float.round(score, 4),
        share: share,
        heading_path: best.heading_path,
        passages:
          pieces |> Enum.take(3) |> Enum.map(fn {piece, _score, _share} -> passage(piece) end),
        cite: %{
          piece_id: best.id,
          title: item.title || best.title,
          source: item.source,
          note_id: item.note_id,
          record_id: item.record_id,
          version: item.version_number,
          address: item.address,
          piece: best.place,
          passage: passage(best)
        }
      }
    end
  end

  defp items(_reader, []), do: %{}

  defp items(reader, ids) do
    KnowledgeItem
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :note_id, :record_id, :title, :source, :version_number, :address])
    |> Ash.read!(tenant: reader.site_id, authorize?: false)
    |> Map.new(&{&1.id, &1})
  end

  defp passage(%{text: text, overlap: overlap}) do
    own = String.slice(text, overlap..-1//1)

    case String.length(own) > @passage do
      true ->
        own |> String.slice(0, @passage) |> String.replace(~r/\s+\S*\z/u, "") |> Kernel.<>("…")

      false ->
        own
    end
  end

  defp plugged(hits, reader, question, base, refused) do
    data = %{hits: hits, reader: reader, question: question.text}

    case Hook.call(after_event(), data) do
      %{hits: answered} when is_list(answered) -> verified(answered, hits, base, reader, refused)
      _cannot -> {hits, length(refused), refused}
    end
  end

  defp verified(answered, hits, base, reader, refused) do
    known = MapSet.new(hits, & &1.cite.piece_id)
    added = for %{cite: %{piece_id: id}} <- answered, not MapSet.member?(known, id), do: id
    readable = readable(base, added)

    kept = Enum.filter(answered, &match?(%{cite: %{piece_id: _id}}, &1))

    {kept, refused_added} =
      kept
      |> Enum.filter(
        &(MapSet.member?(known, &1.cite.piece_id) or MapSet.member?(readable, &1.cite.piece_id))
      )
      |> Enum.split_with(&MapSet.member?(known, &1.cite.piece_id))
      |> then(fn {own, plugged} ->
        {allowed, dropped} = Source.allowed(plugged, reader)
        {Enum.filter(answered, &(&1 in own or &1 in allowed)), dropped}
      end)

    {kept, length(hits) + length(added) - length(kept) + length(refused),
     refused ++ refused_added}
  end

  defp readable(_base, []), do: MapSet.new()

  defp readable(base, ids) do
    base
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id])
    |> Ash.read!()
    |> MapSet.new(& &1.id)
  end

  defp looked(nil), do: Map.new([:personal | @ladder], &{&1, 0})
  defp looked(counts), do: Map.merge(looked(nil), counts)

  defp logged(reader, question, found) do
    KnowledgeSearch
    |> Ash.Changeset.for_create(
      :log,
      %{
        by_id: reader.actor.id,
        caller: reader.caller,
        mode: found.mode,
        question:
          if(KnowledgeSearch.keep_question_days() > 0, do: String.slice(question.text, 0, 1000)),
        hits: length(found.hits),
        arms: found.arms,
        dropped: found.dropped,
        looked_in: found.looked_in,
        run_id: reader.run_id,
        step_id: reader.step_id,
        ms: found.ms
      },
      tenant: reader.site_id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp found(_reader, [], [], _search), do: :ok

  defp found(reader, hits, refused, search) do
    today = Date.utc_today()

    notes =
      for %{note_id: note_id} <- hits,
          is_binary(note_id),
          uniq: true,
          do: %{note_id: note_id, day: today}

    if notes != [],
      do: bulk!(notes, KnowledgeNoteDay, :count, reader, upsert?: true, upsert_identity: :one_day)

    if is_binary(reader.run_id) do
      hits
      |> Enum.map(&{&1, :read})
      |> Kernel.++(Enum.map(refused, &{&1, :not_allowed}))
      |> Enum.with_index(1)
      |> Enum.map(fn {{hit, outcome}, rank} ->
        %{
          run_id: reader.run_id,
          step_id: reader.step_id,
          search_id: search.id,
          item_id: hit.item_id,
          note_id: hit.note_id,
          version_number: hit.cite.version,
          title: if(outcome == :read, do: hit.title),
          scope: hit.scope,
          place: hit.cite.piece,
          rank: rank,
          outcome: outcome,
          by_id: reader.actor.id
        }
      end)
      |> bulk!(KnowledgeRead, :keep, reader)
    end

    :ok
  end

  defp bulk!(rows, resource, action, reader, opts \\ []) do
    %Ash.BulkResult{status: :success} =
      Ash.bulk_create(
        rows,
        resource,
        action,
        [tenant: reader.site_id, authorize?: false, return_records?: false, return_errors?: true] ++
          opts
      )

    :ok
  end
end
