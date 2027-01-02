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
     reader of a run, the scopes from its step out to `:widest` (`:site` unless named); no
     personal note for a reader made with `personal: false` (a run, an eval suite); and a linked
     record's reach tags overlapping the reader's. Every retriever reads through it.
  3. **The arms** (`MishkaAutomation.Knowledge.Retriever`, `"knowledge:retrievers"`): each ready
     one answers its best 50 pieces: `words` always, `meaning` when the site has a live
     embedding space (`MishkaAutomation.Knowledge.Retriever.Meaning`). The question's vector is
     asked for first, outside the arms' transaction. **A search never waits for it**: when a
     budget has no room, or the provider is down, the words arm answers alone, `mode` is
     `:words` and `said` says why. An arm that fails is left out, and the others answer. These are
     the built-in store's (`MishkaAutomation.Knowledge.System.Postgres.arms/3`). A memory kept in
     a store a plugin added (`MishkaAutomation.Knowledge.System`, `"automation:memory"`) is one
     more arm, keyed by the store: it is handed the reader's filter as data
     (`MishkaAutomation.Knowledge.System.Filter`), which it applies before it ranks; its answer is
     checked against that filter again, and its candidates' items are read as the reader in
     Postgres (one read for every store), so only fresh items the reader may read are fused.
  4. **Fusion and narrow first**: weighted reciprocal rank fusion (`fuse/2`, `k = 60`): a piece
     scores `weight × strength / (60 + place)` in each arm, plus a small bonus for a narrower
     scope (`scope_bonus/1`), so a step's own notes come before the site's when they are as
     good. The strength is what the arm says of the piece: the words arm's coverage (the part
     of the question's words it holds, stop words left out), the meaning arm's closeness against
     an average piece, below the site's floor no hit at all
     (`MishkaAutomation.Knowledge.Retriever.Meaning`). Meaning weighs 1 and words the site's
     "How much exact words count" (0.5 unless set), three times as much for a question
     that names something exactly (a quote, a code, a number: `MishkaAutomation.Knowledge.Question`,
     `exact?`); with one kind of arm only, the weights are left aside. `share` is each kind's
     part of the fused score (a hit only meaning found is 100/0); `score` is how well the hit
     answers, 0 to 1, from the arms' strengths and not from its place, so a weak first hit says
     it is weak. A hit that answers under half as well as a full one, or that only the words arm
     found with a best piece holding under a third of the question's words, is `weak: true`, kept
     in its place, so a page labels it a weak match; a question that names something exactly has
     no weak hit. The half stands between what right hits score (0.87 to 1.0 on a site of 8,507
     pieces) and what a question with no answer does (0.37).
  5. **Hits**: the pieces of one item fold into one hit, its best passages with it, and each hit
     carries its citation: the title, the source, the note and its version or the address (and
     a linked record's `record_id`), the piece's place and the passage.
  6. **Verify**: the hits of linked records are read again through their source's own read
     action as the reader, one read per source (`MishkaAutomation.Knowledge.Source.allowed/3`),
     and a hit that read does not answer is dropped and counted on
     `[:mishka_cms, :automation_knowledge, :hit, :refused]`. While that leaves fewer than
     `:limit`, the next hits refill the answer, three rounds at most. A run's refused hits are
     written as "Not allowed" reads (`KnowledgeRead`, `outcome: :not_allowed`, no title).
  7. **Rerank**, when the site picked a reranker (`MishkaAutomation.Knowledge.Reranker.site/1`,
     no query): the best 30 verified hits (`Reranker.candidates/0`, or `:limit` when more) go to
     it and its order wins; the answer is its first `:limit`. A call that fails, or that a
     budget holds, keeps the fused order, and `said` says so. `reranked` says whether it ordered
     this answer.

  ## Options

    * `:limit`, the hits answered: 8 unless named, at most 50;
    * `:passage`, the most letters of a hit's own passage (`cite.passage`): 300 unless named, enough to
      show it; a step that hands the text on asks for the whole piece (`whole_piece/0`);
    * `:widest`, the widest scope a reader of a run reads: `:site` (default), `:project`,
      `:workflow`, `:run` or `:step`;
    * `:memories`, the memory ids to search among the ones the reader may read;
    * `:without`, note ids left out before any arm ranks: what the caller has already;
    * `:arms`, the keys of the retrievers to run (every ready one unless named), so an eval
      compares `["words"]` with the hybrid answer (`MishkaAutomation.Knowledge.Eval`);
    * `:space`, the embedding space the `meaning` arm reads instead of the site's live one (a
      `MishkaAutomation.KnowledgeSpace` with its size): an eval of a space that builds beside the
      live one before it may go live;
    * `:rerank`, `false` to answer the fused order even when the site picked a reranker: an
      eval's run without it beside its run with it;
    * `:log`, `false` to keep no row of the search: no `KnowledgeSearch`, no note's finds of the
      day and no run's reads, so an eval's questions never count as searches people made.

  ## Events

    * `"knowledge:search:before"`: a plugin is handed `%{question, reader, options, refuse: nil}`
      and may answer another `question`, lower `options.limit`, or a sentence in `refuse`.
    * `"knowledge:search:after"`: handed `%{hits, reader, question}`, a plugin may drop or
      annotate a hit. A hit it adds is a whole one (`t:hit/0`), read again through the reader's
      filter, by its `cite.piece_id`, and dropped when the reader may not read it.

  Their plugins run one by one (`MishkaAutomation.Helpers.Chain.checked/3`), and the search fails
  closed, as every gate does:

    * **A plugin that fails refuses the search**, "Refused: a plugin failed: <plugin>.", and the
      plugins after it do not run: it may be the one that hides what this reader must not see. It
      fails when it raises, throws, exits, or answers what its event does not take (a `reader` it
      changed, a `refuse` that is no sentence, a hit with a field missing).
    * **Plugins that cannot run** (the installer is compiling one) refuse it too, and a step may
      try again.
    * **A plugin whose module exports `optional?/0` answering `true` is left out** when it fails:
      the search goes on from what the plugin was handed, and `said` names it. Such a plugin may
      change the question (before), or the order of the hits and add keys of its own to them
      (after). When it refuses, lowers the limit, halts the chain, empties the question, or drops,
      adds or changes a hit, its answer is not used and it counts as failed.

  ## Queries and telemetry

  A page's search makes **five** queries once its reader is made (one more to make it): the
  words arm's two (the ranked ids with the "Looked in" counts per scope, then those pieces), the
  hits' items, the log row (`MishkaAutomation.KnowledgeSearch`) and one upsert of the notes' finds
  of the day (`MishkaAutomation.KnowledgeNoteDay`), however many pieces match (#248). A run's
  search adds one insert of what the step read (`MishkaAutomation.KnowledgeRead`). A question with no word makes none. Whether the
  site has a live embedding space is kept in the node's memory
  (`MishkaAutomation.Knowledge.Spaces`), so a site with none makes no more. With one, the
  `meaning` arm adds two (the ranked vector ids with their distances, then those pieces),
  **seven**, and the question's vector is asked of the embedder once a space and text on the
  node (the budget gate's queries and its usage row's then, `MishkaAutomation.AI.OnProvider`,
  and the read of its provider); the space's centre is read once a
  space and an hour on the node (`MishkaAutomation.Knowledge.Spaces.centre/1`, one more read
  then, none for a space of fewer than 20 vectors, whose first question on a node makes one more call to
  its embedder instead). The arms run in one transaction of search's settings
  (`MishkaAutomation.Knowledge.Retriever.planned/2`: its start, one `set_config`, its end), so
  each query is planned for its own site and vector. `search_test.exs` and `hybrid_test.exs`
  hold the counts, `plans_test.exs` the plans, `search_bench_test.exs` the speed on 10,000
  pieces and `scale_test.exs` (`:scale`) a million (`docs/knowledge.md`, "Scale"). A search
  whose hits hold linked records adds one read per source and round (`linked_test.exs`).

  Span `[:mishka_cms, :automation_knowledge, :search]`: start metadata `site_id`, `caller`; stop
  measurements `hits`, `arms`, `dropped` and metadata `mode` (`:refused` for a search that was
  refused). Never the question.

  `[:mishka_cms, :automation_knowledge, :plugin, :failed]` (`plugin_failed_event/0`) for each plugin
  of the two events that failed: `count: 1`, with `event`, `plugin`, `optional`, `site_id` and
  `caller`. Never the question or a hit.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  import Ash.Expr
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Events
  alias MishkaAutomation.Helpers.Chain
  alias MishkaAutomation.Knowledge.{Parser, Question, Reader, Reranker, Retriever, Source, Spaces}
  alias MishkaAutomation.Knowledge.Retriever.Meaning
  alias MishkaAutomation.Knowledge.System, as: MemorySystem
  alias MishkaAutomation.Knowledge.System.{Filter, Postgres}
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.SiteClock

  alias MishkaAutomation.{
    KnowledgeItem,
    KnowledgeNoteDay,
    KnowledgePiece,
    KnowledgeRead,
    KnowledgeSearch,
    Plugins
  }

  @span [:mishka_cms, :automation_knowledge, :search]
  @plugin_failed [:mishka_cms, :automation_knowledge, :plugin, :failed]
  @arm_limit 50
  @k 60
  @title 0.1
  @weak 0.5
  @ladder [:step, :run, :workflow, :project, :site]
  @depth %{step: 4, run: 3, workflow: 2, personal: 2, repository: 1, project: 1, site: 0}
  @passage 300
  @whole_piece 4_000
  @rounds 3
  @store_piece %{overlap: 0, heading_path: [], title: nil, scope: :site, place: 0, also: []}

  @typedoc "One hit: an item, its best passages and its citation."
  @type hit :: %{
          item_id: String.t(),
          site_id: String.t(),
          note_id: String.t() | nil,
          record_id: String.t() | nil,
          title: String.t() | nil,
          source: String.t(),
          scope: atom(),
          score: float(),
          share: %{meaning: float(), words: float()},
          weak: boolean(),
          found: %{held: non_neg_integer(), asked: pos_integer()} | nil,
          heading_path: [String.t()],
          passages: [String.t()],
          also: [%{note_id: String.t(), title: String.t() | nil, address: String.t() | nil}],
          cite: map()
        }

  @typedoc "What a search answers."
  @type result :: %{
          mode: :words | :hybrid,
          hits: [hit()],
          looked_in: %{atom() => non_neg_integer()},
          arms: [String.t()],
          dropped: non_neg_integer(),
          reranked: boolean(),
          said: String.t() | nil,
          search_id: String.t() | nil
        }

  @doc "The span of one search."
  @spec span_event() :: [atom()]
  def span_event, do: @span

  @typedoc """
  Why a search was refused: a plugin's own sentence, a plugin that failed, or plugins that cannot
  run at this moment.
  """
  @type refusal :: :plugin | :plugin_failed | :not_ready

  @doc "The telemetry of a plugin of a search that failed, see the moduledoc."
  @spec plugin_failed_event() :: [atom()]
  def plugin_failed_event, do: @plugin_failed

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

  @doc """
  The `:passage` that holds a piece whole, at most #{@whole_piece} letters: the default cut makes pieces
  of 512 tokens at most (`MishkaAutomation.Knowledge.Chunker`).
  """
  @spec whole_piece() :: pos_integer()
  def whole_piece, do: @whole_piece

  @doc "Searches `question` as `reader` (see the moduledoc)."
  @spec run(String.t(), Reader.t(), keyword()) :: {:ok, result()} | {:error, String.t()}
  def run(question, %Reader{} = reader, opts \\ []) do
    with {:refused, _why, sentence} <- outcome(question, reader, opts), do: {:error, sentence}
  end

  @doc """
  Searches as `run/3` does, with why a search was refused beside its sentence: for a caller that
  acts on it, as a step that may try again (`:not_ready`) or an eval that grades nothing.
  """
  @spec outcome(String.t(), Reader.t(), keyword()) ::
          {:ok, result()} | {:refused, refusal(), String.t()}
  def outcome(question, %Reader{} = reader, opts \\ []) do
    start = %{site_id: reader.site_id, caller: reader.caller}

    :telemetry.span(@span, start, fn ->
      result = question |> asked(reader, opts) |> answered(reader)

      case result do
        {:ok, found} ->
          {result, %{hits: length(found.hits), arms: length(found.arms), dropped: found.dropped},
           Map.put(start, :mode, found.mode)}

        {:refused, _why, _sentence} ->
          {result, %{hits: 0, arms: 0, dropped: 0}, Map.put(start, :mode, :refused)}
      end
    end)
  end

  @doc """
  `question` and the options as the plugins of `before_event/0` leave them for `reader`, with the optional
  plugins that were left out, or why they refuse it. Nothing is searched.
  """
  @spec asked(String.t(), Reader.t(), keyword()) ::
          {:ok, Question.t(), map(), [module()]} | {:refused, refusal(), String.t()}
  def asked(question, reader, opts) do
    options = options(opts, reader)
    data = %{question: to_string(question), reader: reader, options: options, refuse: nil}

    case judged(before_event(), data, reader, &question_fits?/3) do
      {:ok, %{refuse: refuse}, _left_out} when is_binary(refuse) and refuse != "" ->
        {:refused, :plugin, refuse}

      {:ok, %{question: question, options: %{limit: limit}}, left_out} ->
        {:ok, Question.new(question), %{options | limit: min(limit, options.limit)}, left_out}

      refused ->
        refused
    end
  end

  # The plugins of one of the two events, one by one: each that failed is told on the telemetry,
  # and a gate among them, or plugins that cannot run, refuse the search.
  defp judged(event, data, reader, fits?) do
    case Chain.checked(event, data, fits?) do
      {:ok, _answered, left_out} = done ->
        Enum.each(left_out, &plugin_failed(event, &1, true, reader))
        done

      {:raised, plugin, left_out} ->
        Enum.each(left_out, &plugin_failed(event, &1, true, reader))
        plugin_failed(event, plugin, false, reader)

        {:refused, :plugin_failed,
         plain("default", gettext_noop("Refused: a plugin failed: {$plugin}."),
           plugin: inspect(plugin)
         )}

      :cannot_run ->
        {:refused, :not_ready,
         plain(
           "default",
           gettext_noop("Refused: the search's plugins are not ready. Try again in a moment."),
           []
         )}
    end
  end

  defp plugin_failed(event, plugin, optional?, reader),
    do:
      :telemetry.execute(@plugin_failed, %{count: 1}, %{
        event: event,
        plugin: plugin,
        optional: optional?,
        site_id: reader.site_id,
        caller: reader.caller
      })

  # What a plugin before the search may answer: a gate another question, a limit and a refusal, an
  # optional one another question and nothing else, and never an empty one in its place.
  defp question_fits?(
         :gate,
         %{reader: reader},
         %{question: question, reader: reader, options: %{limit: limit}, refuse: refuse}
       )
       when is_binary(question) and is_integer(limit) and limit >= 0 and
              (is_nil(refuse) or is_binary(refuse)),
       do: String.valid?(question)

  defp question_fits?(:optional, %{question: asked} = given, %{question: question} = answered)
       when is_binary(question),
       do:
         String.valid?(question) and %{answered | question: asked} == given and
           (question == asked or String.trim(question) != "")

  defp question_fits?(_part, _given, _answered), do: false

  # What a plugin after the search may answer: a gate any whole hits, an optional one the same
  # hits in any order, each with every field it had.
  defp hits_fit?(
         part,
         %{reader: reader, question: question, hits: hits},
         %{reader: reader, question: question, hits: answered}
       )
       when is_list(answered),
       do: Enum.all?(answered, &whole?/1) and (part == :gate or same?(hits, answered))

  defp hits_fit?(_part, _given, _answered), do: false

  defp whole?(%{
         item_id: _item,
         note_id: _note,
         record_id: _record,
         title: title,
         source: _source,
         scope: scope,
         score: score,
         share: %{meaning: meaning, words: words},
         passages: passages,
         cite: %{
           piece_id: piece_id,
           title: _title,
           source: _from,
           note_id: _cited,
           record_id: _linked,
           version: _version,
           address: _address,
           piece: _piece,
           passage: passage
         }
       })
       when (is_nil(title) or is_binary(title)) and is_map_key(@depth, scope) and
              is_number(score) and is_number(meaning) and is_number(words) and
              is_binary(piece_id) and is_binary(passage),
       do: Enum.all?(passages, &is_binary/1)

  defp whole?(_hit), do: false

  defp same?(hits, answered) do
    fields = Map.new(hits, &{&1.cite.piece_id, Map.keys(&1)})
    own = Enum.map(answered, &Map.take(&1, Map.get(fields, &1.cite.piece_id, [])))
    Enum.sort(own) == Enum.sort(hits)
  end

  defp options(opts, reader) do
    widest = if opts[:widest] in @ladder, do: opts[:widest], else: :site
    memories = opts[:memories]

    %{
      limit: opts |> Keyword.get(:limit, 8) |> max(1) |> min(@arm_limit),
      passage: opts |> Keyword.get(:passage, @passage) |> max(1) |> min(@whole_piece),
      widest: widest,
      without: opts |> Keyword.get(:without) |> List.wrap(),
      arms: if(is_list(opts[:arms]), do: opts[:arms]),
      space: opts[:space],
      log?: Keyword.get(opts, :log, true) != false,
      rerank?: Keyword.get(opts, :rerank, true) != false,
      memory_ids:
        if(is_list(memories),
          do: Enum.filter(memories, &(&1 in reader.memory_ids)),
          else: reader.memory_ids
        )
    }
  end

  defp answered({:refused, _why, _sentence} = refused, _reader), do: refused

  defp answered({:ok, %Question{tsquery: nil}, _options, left_out}, _reader),
    do:
      {:ok,
       %{
         mode: :words,
         hits: [],
         looked_in: looked(nil),
         arms: [],
         dropped: 0,
         reranked: false,
         said: said(nil, nil, left_out),
         search_id: nil
       }}

  defp answered({:ok, question, options, left_out}, reader) do
    started = System.monotonic_time()
    stores = stores(reader, options.memory_ids)
    base = base(reader, %{options | memory_ids: options.memory_ids -- stored_ids(stores)})
    vector = vector(reader, stores, question, options)

    arms =
      Retriever.planned(reader.site_id, fn ->
        Postgres.arms(base, question, %{
          reader: reader,
          arms: options.arms,
          space: options.space,
          widest: options.widest,
          vector: vector
        })
      end) ++
        stored(stores, question, reader, vector, options)

    reranker = if options.rerank?, do: Reranker.site(reader.site_id)
    take = if reranker, do: max(options.limit, Reranker.candidates()), else: options.limit

    {hits, refused} =
      arms |> fuse(weights(question, reader.site_id)) |> hits(reader, {take, options.passage})

    {hits, order} = reranked(hits, reranker, question, reader)
    hits = Enum.take(hits, options.limit)

    with {:ok, {hits, dropped, refused}, left_out_after} <-
           plugged(hits, reader, question, base, refused) do
      hits = weakened(hits, question)
      looked_in = arms |> Enum.find_value(fn {_key, answer} -> answer.looked_in end) |> looked()
      keys = Enum.map(arms, &elem(&1, 0))
      mode = if Enum.all?(arms, &words?/1), do: :words, else: :hybrid

      search =
        if options.log?,
          do:
            logged(reader, question, %{
              mode: mode,
              hits: hits,
              arms: keys,
              dropped: dropped,
              looked_in: looked_in,
              ms:
                System.convert_time_unit(System.monotonic_time() - started, :native, :millisecond)
            })

      if options.log?, do: found(reader, hits, refused, search)

      {:ok,
       %{
         mode: mode,
         hits: hits,
         looked_in: looked_in,
         arms: keys,
         dropped: dropped,
         reranked: order == :ok and hits != [],
         said: said(vector, order, left_out ++ left_out_after),
         search_id: search && search.id
       }}
    end
  end

  # Why the search answered with less than it has, in one sentence each: nil when it had it all.
  defp said(vector, order, left_out) do
    [by_words(vector), first_order(order) | Enum.map(left_out, &left_out/1)]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> nil
      sentences -> Enum.join(sentences, " ")
    end
  end

  defp by_words({:error, why}),
    do: plain("default", gettext_noop("Searched by words alone. {$why}"), why: why)

  defp by_words(_vector), do: nil

  defp first_order({_held_or_failed, why}),
    do: plain("default", gettext_noop("The hits keep their first order. {$why}"), why: why)

  defp first_order(_ordered), do: nil

  defp left_out(plugin),
    do:
      plain("default", gettext_noop("A plugin failed and was left out: {$plugin}."),
        plugin: inspect(plugin)
      )

  @doc "The arms' weights for `question` on `site_id`, nil for a search of every site (see the moduledoc)."
  @spec weights(Question.t(), String.t() | nil) :: %{String.t() => float()}
  def weights(question, site_id) do
    words = SiteLimits.knowledge_words_weight(site_id)
    %{"meaning" => 1.0, "words" => if(question.exact?, do: words * 3, else: words)}
  end

  defp words?({"words", _answer}), do: true
  defp words?({_key, %{share: :words}}), do: true
  defp words?(_arm), do: false

  # The memories of the search a plugin's store keeps, by store: none, with no work, while no
  # plugin added one or none of these memories is in one.
  defp stores(%Reader{systems: systems}, _memory_ids) when map_size(systems) == 0, do: []

  defp stores(reader, memory_ids) do
    case MemorySystem.stores() do
      [] ->
        []

      installed ->
        memory_ids
        |> Enum.filter(&Map.has_key?(reader.systems, &1))
        |> Enum.group_by(&MemorySystem.of_key(installed, reader.systems[&1]))
        |> Enum.reject(fn {module, _ids} -> module == Postgres end)
    end
  end

  defp stored_ids(stores), do: Enum.flat_map(stores, &elem(&1, 1))

  # Each store's best pieces, handed the reader's filter, checked against it again, and every
  # candidate's item read as the reader (one read for every store): a piece whose item the
  # reader may not read, or that is not fresh, is never fused.
  defp stored([], _question, _reader, _vector, _options), do: []

  defp stored(stores, question, reader, asked, options) do
    vector =
      case asked do
        {:ok, vector} -> vector
        _none -> nil
      end

    answers =
      for {module, memory_ids} <- stores,
          filter = Filter.new(reader, memory_ids, options.widest),
          {:ok, pieces} <- [
            module.search(
              %{
                words: question.text,
                question: question,
                vector: vector,
                filter: filter,
                limit: @arm_limit
              },
              %{site_id: reader.site_id, reader: reader}
            )
          ],
          is_list(pieces),
          do: {module, Enum.filter(pieces, &trusted?(module, filter, &1))}

    allowed = items_allowed(reader, answers, options.without)

    for {module, pieces} <- answers do
      key = Plugins.key(module)

      {key,
       %{
         pieces: fusable(pieces, key, allowed),
         looked_in: nil,
         share: if(vector, do: :meaning, else: :words)
       }}
    end
  end

  defp fusable(pieces, key, allowed) do
    for piece <- Enum.take(pieces, @arm_limit),
        MapSet.member?(allowed, {piece.item_id, piece.memory_id}),
        do: Map.merge(@store_piece, %{piece | id: "#{key}:#{piece.id}"})
  end

  # The question's vector in the pinned space or the site's live one, `{:error, why}`, or nil when
  # nothing of this search ranks by meaning. Asked for before the arms' transaction, since a
  # budget's lock and a provider's answer have no place in it.
  defp vector(reader, stores, question, options) do
    with true <- stores != [] or meaning?(options.arms),
         %{dimensions: size} = space when is_integer(size) <-
           options.space || Spaces.live(reader.site_id) do
      Meaning.vector(space, question.text, Reader.who(reader))
    else
      _no_meaning -> nil
    end
  end

  defp meaning?(arms),
    do:
      (is_nil(arms) or "meaning" in arms) and
        Meaning in Plugins.all(:knowledge_retrievers)

  defp trusted?(module, filter, piece) do
    case shaped?(piece) and Filter.match?(filter, piece) do
      true ->
        true

      false ->
        Parser.dropped(module, :piece)
        false
    end
  end

  defp shaped?(%{id: _id, item_id: item_id, memory_id: memory_id, text: text, scope: scope})
       when is_binary(item_id) and is_binary(memory_id) and is_binary(text) and is_atom(scope),
       do: true

  defp shaped?(_piece), do: false

  defp items_allowed(reader, answers, without) do
    case answers |> Enum.flat_map(&elem(&1, 1)) |> Enum.map(& &1.item_id) |> Enum.uniq() do
      [] ->
        MapSet.new()

      ids ->
        KnowledgeItem
        |> Ash.Query.for_read(:read, %{}, actor: reader.actor, tenant: reader.site_id)
        |> Ash.Query.filter(id in ^ids and state == :fresh)
        |> without(without, expr(is_nil(note_id) or note_id not in ^without))
        |> Ash.Query.select([:id, :memory_id])
        |> Ash.read!()
        |> MapSet.new(&{&1.id, &1.memory_id})
    end
  end

  # The site's reranker orders the verified hits (`MishkaAutomation.Knowledge.Reranker`); none,
  # or a call that fails or is held, keeps the fused order.
  defp reranked(hits, nil, _question, _reader), do: {hits, nil}
  defp reranked([], _reranker, _question, _reader), do: {[], nil}

  defp reranked(hits, reranker, question, reader) do
    documents = Enum.map(hits, &Enum.join([&1.title || "" | &1.passages], "\n\n"))

    {places, outcome} =
      Reranker.order(reranker, question.text, documents, reader.site_id, Reader.who(reader))

    by_place = hits |> Enum.with_index() |> Map.new(fn {hit, place} -> {place, hit} end)
    {Enum.map(places, &by_place[&1]), outcome}
  end

  @doc """
  The reader's filter as a query on the pieces, before any arm matches or ranks (see the
  moduledoc): what every retriever reads through.
  """
  @spec base(Reader.t(), map()) :: Ash.Query.t()
  def base(reader, options) do
    without = Map.get(options, :without, [])

    KnowledgePiece
    |> Ash.Query.for_read(:read, %{}, actor: reader.actor, tenant: reader.site_id)
    |> Ash.Query.filter(memory_id in ^options.memory_ids)
    |> findable(reader.tags)
    |> ladder(reader, options.widest)
    |> own(reader)
    |> without(without, expr(is_nil(item.note_id) or item.note_id not in ^without))
  end

  @doc """
  `query`, a read of pieces as a person, kept to what any search may find: the pieces of fresh items,
  and of a linked record only with one of the person's reach `tags`. Each is read with what the arms
  and a hit need.
  """
  @spec findable(Ash.Query.t(), [String.t()]) :: Ash.Query.t()
  def findable(query, tags) do
    query
    |> Ash.Query.filter(item.state == :fresh)
    |> Ash.Query.filter(
      fragment("? = '{}'::text[]", reach) or fragment("? && ?::text[]", reach, ^tags)
    )
    |> Ash.Query.select([
      :id,
      :site_id,
      :item_id,
      :memory_id,
      :place,
      :text,
      :title,
      :heading_path,
      :overlap,
      :scope,
      :owner_id,
      :project_id,
      :workflow_id,
      :run_id,
      :step_id,
      :reach,
      :also
    ])
  end

  # A reader whose answers others read (a run, an eval suite) reads no personal note, not even
  # its own person's (`MishkaAutomation.Knowledge.Reader`, `personal`).
  defp own(query, %Reader{personal: false}), do: Ash.Query.filter(query, scope != :personal)
  defp own(query, _reader), do: query

  defp without(query, [], _others), do: query
  defp without(query, _notes, others), do: Ash.Query.filter(query, ^others)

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
  Weighted reciprocal rank fusion (`k = 60`) of `arms`, a list of `{key, %{pieces: pieces}}` in
  each arm's order, with `weights` (`%{"words" => w, "meaning" => w}`, 1 each unless named). A
  piece scores `weight × strength / (60 + place)` in each arm that found it, plus its scope's
  bonus (`scope_bonus/1`). Its `strength`, 0 to 1, is what its arm says of it (the `:strength`
  metadata: the words arm's coverage of the question, the meaning arm's closeness), 1 when the
  arm says nothing, so a piece that holds one word of a long question, or is barely closer than
  an average piece, adds little however high its arm placed it.

  A title that holds the question's words weighs up to a tenth more (the `:titled` metadata of the
  words arm, 0 to 1): more than the narrowest scope's bonus, so a note named what was asked comes
  before a narrower one that only says those words.

  Answers `{piece, fused, share, score}` best first:

    * `share`, each kind of arm's part of the fused score, 0 to 1: `words` the words arm (and an
      arm whose answer says `share: :words`, a store a plugin added that ranks by words), every
      other arm `meaning`. A piece only one kind found is all its own (100/0);
    * `score`, how well the piece answers the question, 0 to 1, and not its place: each kind's
      strength times its weight against the largest weight among the arms, joined as
      `1 - (1 - a)(1 - b)`, so a piece both arms find well is above one only one finds.

  A tie is ranked by the item, the one kept first before the others, and by the piece's place in it:
  never by the piece's id, which follows the order the index jobs ran in and changes with each new cut.
  """
  @spec fuse([{String.t(), %{pieces: [map()]}}], map()) :: [{map(), float(), map(), float()}]
  def fuse(arms, weights \\ %{}) do
    kinds = Enum.map(arms, &kind/1)
    weights = if kinds |> MapSet.new() |> MapSet.size() > 1, do: weights, else: %{}
    top = kinds |> Enum.map(&weight(weights, &1)) |> Enum.max(fn -> 1.0 end)

    arms
    |> Enum.zip(kinds)
    |> Enum.flat_map(&parts(&1, weights))
    |> Enum.group_by(fn {piece, _kind, _part, _found} -> piece.id end)
    |> Enum.map(fn {_id, [{piece, _kind, _part, _found} | _rest] = parts} ->
      by_kind = Enum.reduce(parts, %{}, &by_kind/2)
      fused = by_kind |> Map.values() |> Enum.sum_by(&elem(&1, 0))

      {piece, fused + scope_bonus(piece.scope), share(by_kind, fused), score(by_kind, top)}
    end)
    |> Enum.sort_by(fn {piece, fused, _share, _score} -> {-fused, tie(piece)} end)
  end

  defp tie(piece), do: {Map.get(piece, :item_id), Map.get(piece, :place), piece.id}

  # Each piece of one arm: its kind, its part of the fused score and its weighed strength.
  defp parts({{_key, %{pieces: pieces}}, kind}, weights) do
    weight = weight(weights, kind)

    pieces
    |> Enum.with_index(1)
    |> Enum.map(fn {piece, place} ->
      strength = strength(piece)
      titled = 1 + @title * titled(piece)
      {piece, kind, weight * strength * titled / (@k + place), strength * weight}
    end)
  end

  defp by_kind({_piece, kind, part, found}, acc),
    do: Map.update(acc, kind, {part, found}, fn {p, f} -> {p + part, max(f, found)} end)

  defp kind({"words", _answer}), do: "words"
  defp kind({_key, %{share: :words}}), do: "words"
  defp kind(_arm), do: "meaning"

  defp weight(weights, kind), do: weights |> Map.get(kind, 1.0) |> :erlang.float()

  defp strength(%{__metadata__: %{strength: strength}}) when is_number(strength),
    do: strength |> max(0.0) |> min(1.0)

  defp strength(%{strength: strength}) when is_number(strength),
    do: strength |> max(0.0) |> min(1.0)

  defp strength(_piece), do: 1.0

  defp titled(%{__metadata__: %{titled: titled}}) when is_number(titled),
    do: titled |> max(0.0) |> min(1.0)

  defp titled(_piece), do: 0.0

  defp share(by_kind, fused) when fused > 0 do
    words = by_kind |> Map.get("words", {0.0, 0.0}) |> elem(0)
    %{words: Float.round(words / fused, 3), meaning: Float.round((fused - words) / fused, 3)}
  end

  defp share(by_kind, _fused) do
    words = if Map.has_key?(by_kind, "words"), do: 1.0, else: 0.0
    %{words: words, meaning: 1.0 - words}
  end

  defp score(_by_kind, top) when top <= 0, do: 0.0

  defp score(by_kind, top) do
    missed =
      by_kind
      |> Map.values()
      |> Enum.reduce(1.0, fn {_part, found}, acc -> acc * (1 - min(found / top, 1.0)) end)

    Float.round(1 - missed, 2)
  end

  @doc """
  The fused pieces (`fuse/2`) folded into `{hits, refused}`: the pieces of one item are one hit, in the
  order of their best piece, each with its item's `site_id`. A linked record's hit is kept only when its
  source's read, as `reader`, still answers it, and the next best ones refill the answer, for at most three
  rounds. `most` is how many hits, and the most letters of each one's passage.

  `reader` is who searches one site, or `%{items: fun, allowed: fun}` for a search of every site
  (`MishkaAutomation.Knowledge.Search.Everywhere`): `items` answers the items of ids by id and `allowed`
  splits hits as `MishkaAutomation.Knowledge.Source.allowed/3` does.
  """
  @spec hits(
          [{map(), float(), map(), float()}],
          Reader.t() | map(),
          {pos_integer(), pos_integer()}
        ) ::
          {[hit()], [hit()]}
  def hits([], _reader, _most), do: {[], []}

  def hits(scored, %Reader{} = reader, most),
    do: hits(scored, %{items: &items(reader, &1), allowed: &Source.allowed(&1, reader)}, most)

  def hits(scored, reads, most) do
    scored
    |> Enum.group_by(fn {piece, _fused, _share, _score} -> piece.item_id end)
    |> Enum.map(fn {item_id, [{best, fused, share, score} | _rest] = pieces} ->
      {item_id, best, {fused, score}, share, pieces}
    end)
    |> Enum.sort_by(fn {_item_id, best, {fused, _score}, _share, _pieces} ->
      {-fused, tie(best)}
    end)
    |> rounds(reads, most, {[], []}, @rounds)
  end

  defp rounds(_folded, _reads, _most, {kept, refused}, 0), do: {kept, refused}
  defp rounds([], _reads, _most, {kept, refused}, _left), do: {kept, refused}

  defp rounds(folded, reads, {limit, passage} = most, {kept, refused}, left) do
    {window, rest} = Enum.split(folded, limit - length(kept))
    {allowed, dropped} = window |> built(reads, passage) |> reads.allowed.()
    found = {kept ++ allowed, refused ++ dropped}

    case length(elem(found, 0)) < limit and dropped != [] do
      true -> rounds(rest, reads, most, found, left - 1)
      false -> found
    end
  end

  defp built(folded, reads, most) do
    ids =
      Enum.flat_map(folded, fn {item_id, _best, _fused, _share, pieces} ->
        [item_id | also(pieces)]
      end)

    items = reads.items.(ids)

    for {item_id, best, {_fused, score}, share, pieces} <- folded,
        item = items[item_id],
        item != nil,
        also = for(other <- also(pieces), named?(items[other]), do: items[other]) do
      %{
        record_id: item.record_id,
        item_id: item_id,
        site_id: item.site_id,
        note_id: item.note_id,
        title: item.title || best.title,
        source: item.source,
        scope: best.scope,
        score: score,
        share: share,
        weak: weak?(best, share, score),
        from_outside: Enum.any?([item | also], & &1.from_outside),
        found: found(best, share),
        heading_path: best.heading_path,
        passages:
          pieces
          |> Enum.take(3)
          |> Enum.map(fn {piece, _fused, _share, _score} -> passage(piece, @passage) end),
        also: Enum.map(also, &Map.take(&1, [:note_id, :title, :address])),
        cite: %{
          piece_id: best.id,
          title: item.title || best.title,
          source: item.source,
          note_id: item.note_id,
          record_id: item.record_id,
          version: item.version_number,
          address: item.address,
          dated_on: item.dated_on,
          piece: best.place,
          passage: passage(best, most)
        }
      }
    end
  end

  defp named?(%{note_id: note_id, state: :fresh}), do: is_binary(note_id)
  defp named?(_not_read_or_old), do: false

  # The other notes of the memory that say what the hit's passages say
  # (`MishkaAutomation.Knowledge.System.Postgres`), in the order of the passages.
  defp also(pieces),
    do:
      pieces
      |> Enum.take(3)
      |> Enum.flat_map(fn {piece, _fused, _share, _score} -> Map.get(piece, :also) || [] end)
      |> Enum.uniq()

  # A hit only the words arm found is as good as the part of the question's words it holds.
  defp weak?(best, %{meaning: meaning}, _score) when meaning <= 0, do: strength(best) < 1 / 3
  defp weak?(_best, _share, score), do: score < @weak

  # How many of the question's words the best piece of a hit only the words arm found holds.
  defp found(%{__metadata__: %{found: {held, asked}}}, %{meaning: meaning}) when meaning <= 0,
    do: %{held: held, asked: asked}

  defp found(_best, _share), do: nil

  @doc "`hits` with `weak` kept or set: a question that names something exactly trusts its words, so none of its hits is weak."
  @spec weakened([hit()], Question.t()) :: [hit()]
  def weakened(hits, %{exact?: true}), do: Enum.map(hits, &Map.put(&1, :weak, false))
  def weakened(hits, _question), do: Enum.map(hits, &Map.put_new(&1, :weak, false))

  defp items(reader, ids) do
    KnowledgeItem
    |> Ash.Query.for_read(:read, %{}, tenant: reader.site_id, authorize?: false)
    |> items_of(ids)
  end

  @doc "The items of `ids`, by id, with what a hit says of them, read through `query`."
  @spec items_of(Ash.Query.t(), [String.t()]) :: %{String.t() => KnowledgeItem.t()}
  def items_of(query, ids) do
    query
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([
      :id,
      :site_id,
      :note_id,
      :record_id,
      :title,
      :source,
      :version_number,
      :address,
      :from_outside,
      :state,
      :dated_on
    ])
    |> Ash.read!(page: false)
    |> Map.new(&{&1.id, &1})
  end

  defp passage(%{text: text, overlap: overlap}, most) do
    own = String.slice(text, overlap..-1//1)

    case String.length(own) > most do
      true ->
        own |> String.slice(0, most) |> String.replace(~r/\s+\S*\z/u, "") |> Kernel.<>("…")

      false ->
        own
    end
  end

  @doc """
  `hits` as the plugins of `after_event/0` leave them for `reader`, with how many were dropped, the
  `refused` ones with what they added and the reader may not read, and the optional plugins that were left
  out; or why a plugin that failed refuses the search. A hit they added is read through `base`.
  """
  @spec plugged([hit()], Reader.t(), Question.t(), Ash.Query.t(), [hit()]) ::
          {:ok, {[hit()], non_neg_integer(), [hit()]}, [module()]}
          | {:refused, refusal(), String.t()}
  def plugged(hits, reader, question, base, refused) do
    data = %{hits: hits, reader: reader, question: question.text}

    with {:ok, %{hits: answered}, left_out} <-
           judged(after_event(), data, reader, &hits_fit?/3),
         do: {:ok, verified(answered, hits, base, reader, refused), left_out}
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

  defp looked(nil), do: Map.new([:personal, :repository | @ladder], &{&1, 0})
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
    today = SiteClock.today(reader.site_id)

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
