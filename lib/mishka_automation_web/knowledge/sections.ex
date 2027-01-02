# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Knowledge.Sections do
  @moduledoc """
  The Knowledge page's own sections (#233, design board Knowledge), each a `:panel` part of
  `automation.knowledge` (`MishkaAutomation.Hooks.KnowledgePage`), drawn with the page's
  `context`:

      %{actor:, site_id:, numbers:, kinds:, trail:, find:, meaning?:, filters:, memories_state:,
        notes_state:, may:, live_held:}

  `numbers`, `kinds`, `trail` and `find` are `Phoenix.LiveView.AsyncResult`s of the page's reads
  (`MishkaAutomation.Knowledge.Numbers`, the trail of replaced notes, a search); `filters` the
  address's `scope`, `kind`, `mem`, `by`, `q` and `per`; `meaning?` whether the site has a live
  embedding space (`MishkaAutomation.Knowledge.Spaces.live/1`, the node's cache), without which
  search finds by words alone and Find by meaning is "Find a note"; the two `*_state`s the gervaz
  `url_state`s of the memories' and the notes' tables; `may` what the person may do
  (`memory?`, `write?`). A press sends the page an event (`knowledge_memory`, `knowledge_scope`,
  `knowledge_kind`, `knowledge_clear`, `knowledge_clear_all`, `knowledge_more`,
  `knowledge_find`, `knowledge_try`, `knowledge_system`, `knowledge_add_memory`), so a section
  draws and the page decides.

  ## Test ids

  `knowledge-numbers` with `knowledge-number-<notes|pieces|searches|found|asking>`;
  `knowledge-memories-section` with `knowledge-add-memory`, the cards' (`MishkaAutomationWeb.Templates.KnowledgeMemoryCards`),
  `knowledge-systems` and each `knowledge-system-<key>`; `knowledge-find` with
  `knowledge-find-input`, `knowledge-find-ms`, `knowledge-find-said` (why it searched by
  words alone, or kept its first order), `knowledge-looked-in` (each
  `knowledge-looked-<scope>`, `data-count`), `knowledge-find-skeleton`, `knowledge-hit` (with
  `data-scope`), `knowledge-find-empty` and each `knowledge-try`; `knowledge-scopes` with each
  `knowledge-ring-<scope>` (`aria-pressed`, `data-count`); `knowledge-trail` with each
  `knowledge-trail-note` and `knowledge-trail-empty`; `knowledge-notes-section` with
  `knowledge-notes-count`, `knowledge-filter-clear`, `knowledge-kinds`, `knowledge-notes-heading`
  (`#notes-heading`, which a memory card's press focuses, so the page brings the list into view),
  `knowledge-notes-of` (the same heading while a memory's card is pressed: "Notes in Blog check")
  and `knowledge-notes-show-all`, `knowledge-tidy-clean` ("Clean what is here", `MishkaAutomationWeb.Knowledge.TidyActions`) with
  `knowledge-tidy-running`, `knowledge-tidied` and `knowledge-tidy-undo`, `knowledge-notes-linked` (a memory of a linked system picked: read only, its pages
  searched where they are, listed by `MishkaAutomationWeb.Templates.KnowledgeMemoryPages`), the
  cards' (`MishkaAutomationWeb.Templates.KnowledgeNoteCards`), `knowledge-notes-more` and
  `knowledge-notes-end`; `knowledge-share-section` with `knowledge-share-lessons`,
  `knowledge-share-count` (`data-count`) and the rows'
  (`MishkaAutomationWeb.Templates.KnowledgeShareRows`); `knowledge-reads-section` with `knowledge-reads-count` and the rows'
  (`MishkaAutomationWeb.Templates.KnowledgeRunReads`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.{NoteForm, Numbers, Systems}
  alias MishkaAutomationWeb.Checks.Section
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Knowledge.Words
  alias MishkaCmsCore.Localized

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @h2 "m-0 text-[15px] font-semibold tracking-[-0.01em] text-[#17161a]"
  @sub "text-[12.5px] font-medium leading-[1.5] text-[#6f6d68]"
  @lbl "text-[10.5px] font-bold uppercase tracking-[0.06em] text-[#8a877f]"
  @chip "inline-flex items-center gap-1 rounded-full border border-[#ecebe6] bg-[#faf9f6] px-2 py-0.5 text-[11px] font-semibold text-[#5c5a54]"
  @b2 "mk-b2 inline-flex cursor-pointer items-center justify-center gap-1.5 rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-[12.5px] font-bold text-[#3a382f]"
  @tiles %{
    l: "bg-[#eeedfb] text-[#4f4bcc]",
    b: "bg-[#eef1fb] text-[#3d55b8]",
    g: "bg-[#e9f6ef] text-[#177a53]",
    a: "bg-[#fbf0e3] text-[#8a5a00]"
  }
  @ladder [:step, :run, :workflow, :project, :site]
  # No ring of their own: a repository's lessons are read by coding agents alone, one's own by nobody else.
  @beside [:repository, :personal]
  @rings [
    {:site, "rounded-[20px] bg-[#fcfcfe] p-[9px]"},
    {:project, "mt-[7px] rounded-[17px] bg-[#f6f5fd] p-[9px]"},
    {:workflow, "mt-[7px] rounded-[14px] bg-[#efeefb] p-[9px]"},
    {:run, "mt-[7px] rounded-[11px] bg-[#e6e4f8] p-[9px]"},
    {:step, "mt-[7px] rounded-lg bg-[#d9d7f4] px-[9px] py-1.5"}
  ]

  @doc "The page's cards' frame, its heading and its sentence."
  def card_class, do: @card

  @doc """
  The id of the table `id` for the page's `context`: its own while a master narrows a page of every site
  to one (`?site=`), so its rows start over as that site's.
  """
  @spec table_id(String.t(), map()) :: String.t()
  def table_id(id, %{filters: %{"site" => site_id}}), do: id <> "-" <> site_id
  def table_id(id, _context), do: id

  ## The numbers

  @doc """
  The five numbers across the page: Notes, Pieces you can read (the pieces search reads for this
  person, so fewer than Settings counts for the whole space when others keep personal notes),
  Searches today, Found something, Asking to be shared.
  """
  def numbers(assigns) do
    numbers = ok(assigns.context.numbers)
    assigns = assign(assigns, tiles: tiles(numbers), read?: not is_nil(numbers))

    ~H"""
    <div
      class="grid grid-cols-5 gap-3.5 max-[1100px]:grid-cols-3 max-[640px]:grid-cols-2"
      data-testid="knowledge-numbers"
    >
      <div
        :for={tile <- @tiles}
        class={[card_class(), "flex items-center gap-3 px-4 py-3.5"]}
        data-testid={"knowledge-number-" <> tile.key}
      >
        <span class={[
          "flex size-[38px] flex-none items-center justify-center rounded-[10px]",
          Map.fetch!(tiles_map(), tile.tone)
        ]}>
          <Components.glyph name={tile.icon} size={18} />
        </span>
        <div class="min-w-0">
          <div class="text-[10.5px] font-bold text-[#6f6d68]">{tile.label}</div>
          <div class={[
            "flex h-[25px] items-center overflow-hidden text-xl font-semibold tracking-[-0.02em] text-[#17161a]",
            Components.space_font()
          ]}>
            <span :if={@read?} class="mk-tick" id={"knowledge-tick-#{tile.key}-#{tile.value}"}>
              {tile.value}
            </span>
            <span :if={!@read?} class="mk-skel mk-late h-5 w-12 rounded-md"></span>
          </div>
          <div class={["text-[11px] font-medium text-[#6f6d68]", !tile[:fix] && "truncate"]}>
            {if @read?, do: tile.note}
          </div>
          <.link
            :if={tile[:fix]}
            navigate={tile.fix}
            class="text-[11px] font-bold text-[#4f4bcc] no-underline hover:underline"
            data-testid={"knowledge-number-" <> tile.key <> "-fix"}
          >
            {gettext("Open its settings")}
          </.link>
        </div>
      </div>
    </div>
    """
  end

  defp tiles_map, do: @tiles

  defp tiles(nil), do: tiles(%{notes: nil, pieces: nil, searches: nil})

  defp tiles(numbers) do
    notes = numbers.notes || %{total: 0, scopes: 0, waiting: 0}
    pieces = numbers.pieces || %{count: 0, embedded: nil}
    searches = numbers.searches || %{count: 0, found: nil, usual_ms: nil}

    [
      %{
        key: "notes",
        label: gettext("Notes"),
        value: Localized.number(notes.total),
        note: in_scopes(notes.scopes),
        icon: "book",
        tone: :l
      },
      %{
        key: "pieces",
        label: gettext("Pieces you can read"),
        value: Localized.number(pieces.count),
        note: embedded(pieces),
        fix: pieces[:failure] && Routes.settings_path("knowledge"),
        icon: "grid",
        tone: :b
      },
      %{
        key: "searches",
        label: gettext("Searches today"),
        value: Localized.number(searches.count),
        note: usual(searches.usual_ms),
        icon: "search",
        tone: :g
      },
      %{
        key: "found",
        label: gettext("Found something"),
        value: (searches.found && "#{searches.found}%") || "–",
        note: gettext("of searches"),
        icon: "checkc",
        tone: :g
      },
      %{
        key: "asking",
        label: gettext("Asking to be shared"),
        value: Localized.number(notes.waiting),
        note: waiting(notes.waiting),
        icon: "user",
        tone: :a
      }
    ]
  end

  @doc "The words under Notes: \"in 6 scopes\"."
  @spec in_scopes(non_neg_integer()) :: String.t()
  def in_scopes(0), do: gettext("in no scope yet")

  def in_scopes(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{in 1 scope}}\n* {{in {$count} scopes}}",
        count: count
      )

  @doc "The words under Pieces: \"full text only\" until an embedder is set, and what waits for its model when that cannot be asked."
  @spec embedded(map()) :: String.t()
  def embedded(%{failing: failing}) when failing > 0,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{on 1 site the embedding model can't be asked now}}\n* {{on {$count} sites the embedding model can't be asked now}}",
        count: failing
      )

  def embedded(%{embedded: nil}), do: gettext("full text only")
  def embedded(%{count: 0}), do: gettext("none embedded yet")

  def embedded(%{count: count, embedded: embedded, failure: why}) when is_binary(why) do
    case max(count - embedded, 0) do
      0 ->
        gettext("all embedded; the embedding model can't be asked now")

      waiting ->
        gettext(
          ".input {$n :number}\n.match $n\none {{1 waits for the embedding model, which can't be asked now}}\n* {{{$n} wait for the embedding model, which can't be asked now}}",
          n: waiting
        )
    end
  end

  def embedded(%{count: count, embedded: embedded}),
    do: gettext("{$percent}% embedded", percent: Numbers.percent(embedded, count))

  @doc "The words under Searches today: \"usual time 38 ms\"."
  @spec usual(non_neg_integer() | nil) :: String.t()
  def usual(nil), do: gettext("none timed yet")
  def usual(ms), do: gettext("usual time {$ms} ms", ms: ms)

  defp waiting(0), do: gettext("nothing waits")
  defp waiting(_count), do: gettext("wait for a person")

  ## Memories

  @doc "The memory cards, Add a memory and the memory systems of the site."
  def memories(assigns) do
    assigns = assign(assigns, :systems, Systems.all())

    ~H"""
    <section class={[card_class(), "p-5"]} data-testid="knowledge-memories-section">
      <div class="flex flex-wrap items-start justify-between gap-3">
        <div>
          <h2 class={h2()}>{gettext("Memories")}</h2>
          <div class={["mt-[3px]", sub()]}>
            {gettext(
              "A memory is a shelf of notes. Share one with the whole site, keep one for a single project, or keep one for yourself. Press one to see only its notes."
            )}
          </div>
        </div>
        <button
          :if={@context.may.memory?}
          type="button"
          phx-click="knowledge_add_memory"
          class={[b2(), "h-9 phx-click-loading:opacity-60"]}
          data-testid="knowledge-add-memory"
        >
          <Components.glyph name="plus" size={13} stroke="2.2" />{gettext("Add a memory")}
        </button>
      </div>
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id={table_id("knowledge-memories-table", @context)}
        resource={MishkaAutomation.KnowledgeMemory}
        current_user={@context.actor}
        url_state={@context.memories_state}
      />
      <div
        class="mt-3 flex flex-wrap items-center gap-2 max-[640px]:items-start"
        data-testid="knowledge-systems"
      >
        <span class={lbl()}>{(@context.site_id && gettext("Memory systems on this site")) ||
          gettext("Memory systems on every site")}</span>
        <button
          :for={system <- @systems}
          type="button"
          phx-click="knowledge_system"
          phx-value-key={system.key}
          class={[chip(), "mk-b2 cursor-pointer"]}
          data-testid={"knowledge-system-" <> system.key}
        >
          {Systems.label(system)} · {Systems.store(system)}
        </button>
        <button
          type="button"
          phx-click="knowledge_system"
          phx-value-key="plugin"
          class={[chip(), "mk-b2 cursor-pointer border-dashed bg-white"]}
          data-testid="knowledge-system-plugin"
        >
          {gettext("Add a system through a plugin")}
        </button>
        <span class={[sub(), "ms-auto text-[11.5px] max-[640px]:ms-0"]}>
          {gettext("In the builder, a step picks which memories it reads and which one it writes.")}
        </span>
      </div>
    </section>
    """
  end

  ## Find by meaning

  @doc """
  Find by meaning: the question, its time, \"Looked in\" and the hits, best first, each with its
  match strength. While no model for embeddings is on it finds by words alone: titled "Find a
  note", it says so in place of the meaning and exact words legend.
  """
  def find(assigns) do
    find = assigns.context.find
    question = assigns.context.filters["q"] || ""
    result = found(find)

    assigns =
      assign(assigns,
        meaning?: Map.get(assigns.context, :meaning?, true),
        question: question,
        finding?: question != "" and find.loading != nil,
        result: result,
        hits: (result && Enum.map(result.hits, &hit(&1, assigns.context.site_id))) || [],
        looked: looked(result),
        ms: result && result[:ms],
        said: result && result[:said]
      )

    ~H"""
    <section class={[card_class(), "h-full p-5"]} data-testid="knowledge-find">
      <div class="flex items-center justify-between gap-2.5">
        <h2 class={h2()} data-testid="knowledge-find-title">
          {(@meaning? && gettext("Find by meaning")) || gettext("Find a note")}
        </h2>
        <span
          :if={!@meaning?}
          class={[sub(), "text-[11px]"]}
          data-testid="knowledge-find-words-only"
        >
          {gettext("By words until a model for embeddings is on")}
        </span>
        <span
          :if={@meaning?}
          class={[sub(), "flex items-center gap-2.5 text-[11px]"]}
          data-testid="knowledge-find-legend"
        >
          <span class="inline-flex items-center gap-[5px]">
            <span class="size-[9px] rounded-[3px] bg-[#5b57d6]"></span>{gettext("meaning")}
          </span>
          <span class="inline-flex items-center gap-[5px]">
            <span class="size-[9px] rounded-[3px] bg-[#1f9d6b]"></span>{gettext("exact words")}
          </span>
        </span>
      </div>
      <form
        id="knowledge-find-form"
        phx-change="knowledge_find"
        phx-submit="knowledge_find"
        class="relative mt-3"
      >
        <input
          type="text"
          name="q"
          value={@question}
          maxlength="1000"
          phx-debounce="400"
          autocomplete="off"
          placeholder={gettext("Ask in your own words…")}
          aria-label={(@meaning? && gettext("Find a note by meaning")) || gettext("Find a note")}
          class="mk-in h-[42px] w-full rounded-[11px] border border-[#e2e0d9] bg-white pe-[70px] ps-[38px] text-[13px] font-medium text-[#3a382f] outline-none"
          data-testid="knowledge-find-input"
        />
        <span class="pointer-events-none absolute start-[13px] top-[13px] flex text-[#6f6d68]">
          <Components.glyph name="search" size={15} />
        </span>
        <span
          class={[
            "absolute end-[13px] top-[13px] text-[11px] text-[#6f6d68]",
            Components.mono_font()
          ]}
          data-testid="knowledge-find-ms"
        >
          {(@finding? && "…") || (@ms && Localized.number(@ms) <> " ms")}
        </span>
      </form>
      <p
        :if={!@finding? && @said}
        class="m-0 mt-2.5 rounded-[10px] bg-[#fdf3dc] px-3 py-2 text-[11.5px] font-semibold text-[#8a5a00]"
        data-testid="knowledge-find-said"
      >
        {@said}
      </p>
      <div class="mt-2.5 flex flex-wrap items-center gap-[5px]" data-testid="knowledge-looked-in">
        <span class={[lbl(), "me-[3px]"]}>{gettext("Looked in")}</span>
        <span :for={{scope, count, last?} <- @looked} class="inline-flex items-center gap-[5px]">
          <span
            class={[
              chip(),
              count not in [nil, 0] && "border-[#c3c1f0] bg-[#f2f1fc] text-[#4f4bcc]"
            ]}
            data-testid={"knowledge-looked-#{scope}"}
            data-count={count}
          >
            {Words.scope_name(scope)}
            <span :if={count} class={["text-[10.5px]", Components.mono_font()]}>
              {Localized.number(count)}
            </span>
          </span>
          <span :if={!last?} class="text-[11px] text-[#a8a5a0]">›</span>
        </span>
      </div>
      <div class="mt-3 flex flex-col gap-2">
        <div :if={@finding?} class="flex flex-col gap-2" data-testid="knowledge-find-skeleton">
          <span :for={_ <- 1..3} class="mk-skel block h-[58px] rounded-xl"></span>
        </div>
        <div :if={!@finding?} class="flex flex-col gap-2">
          <.link
            :for={hit <- @hits}
            navigate={hit.path}
            class="mk-card flex items-start gap-3 rounded-xl border border-[#f0efea] bg-[#fbfaf8] px-3 py-2.5 text-inherit no-underline"
            data-testid="knowledge-hit"
            data-scope={hit.scope}
          >
            <div
              class="w-[46px] flex-none"
              title={hit.about}
            >
              <div
                class={[
                  "font-semibold text-[#17161a]",
                  (hit.counted? && "whitespace-nowrap text-[12px]") || "text-[15px]",
                  Components.space_font()
                ]}
                data-testid="knowledge-hit-score"
              >
                {hit.score}
              </div>
              <div
                class="text-[9.5px] font-bold uppercase tracking-[0.06em] text-[#8a877f]"
                data-weak={to_string(hit.weak)}
              >
                {hit.label}
              </div>
              <div class="mt-[5px] flex h-[5px] overflow-hidden rounded-[3px] bg-[#ecebe6]">
                <span class="bg-[#5b57d6]" style={"width: #{hit.meaning}%"}></span>
                <span class="bg-[#1f9d6b]" style={"width: #{hit.words}%"}></span>
              </div>
            </div>
            <div class="min-w-0 flex-auto">
              <div class="text-[12.5px] font-bold text-[#17161a]">{hit.title}</div>
              <Components.site_label
                :if={hit.site}
                name={hit.site}
                testid="knowledge-hit-site"
              />
              <div class={[sub(), "mt-0.5 text-[11.5px]"]}>{hit.passage}</div>
              <div
                :if={hit.also != ""}
                class={[sub(), "mt-0.5 text-[11.5px] [overflow-wrap:anywhere]"]}
                data-testid="knowledge-hit-also"
              >
                {gettext("Also in: {$notes}", notes: hit.also)}
              </div>
            </div>
            <span class={chip()}>{Words.scope_name(hit.scope)}</span>
          </.link>
          <div
            :if={@hits == []}
            class="flex flex-col items-center gap-1.5 rounded-xl border border-dashed border-[#e1dfd8] px-4 py-[26px] text-center"
            data-testid="knowledge-find-empty"
          >
            <span class="flex size-10 items-center justify-center rounded-xl bg-[#f2f1ec] text-[#5c5a54]">
              <Components.glyph name="search" size={18} />
            </span>
            <div class="text-sm font-bold text-[#17161a]">
              {(@question == "" && gettext("Ask something")) || gettext("Nothing was found")}
            </div>
            <div class={[sub(), "max-w-[380px] [overflow-wrap:anywhere]"]}>
              {no_hits(@question, @result, @meaning?)}
            </div>
            <div class="mt-1.5 flex flex-wrap justify-center gap-1.5">
              <button
                :for={example <- examples()}
                type="button"
                phx-click="knowledge_try"
                phx-value-q={example}
                class={[chip(), "mk-b2 cursor-pointer"]}
                data-testid="knowledge-try"
              >
                {example}
              </button>
            </div>
          </div>
        </div>
      </div>
      <div class={[sub(), "mt-3 text-[11.5px]"]}>
        {gettext("This is the search a step runs with the tool")}
        <.link
          navigate={Routes.tool_path("knowledge.search")}
          class={["font-semibold no-underline", Components.mono_font()]}
        >
          knowledge.search
        </.link>. {gettext(
          "It starts at the step and widens only as far as the run may see."
        )}
      </div>
    </section>
    """
  end

  @doc "The three questions Find by meaning offers before a person asks one."
  @spec examples() :: [String.t()]
  def examples,
    do: [
      gettext("how do we serve many sites from one install"),
      gettext("what are the prices"),
      gettext("rules for comments")
    ]

  # A search that ended with no answer is said, never drawn as the hits of the question before it.
  defp found(%Phoenix.LiveView.AsyncResult{failed: failed}) when not is_nil(failed),
    do: %{
      hits: [],
      refused: gettext("The search stopped before it answered. Try again in a moment.")
    }

  defp found(find), do: ok(find)

  defp no_hits("", _result, true),
    do:
      gettext(
        "Write what you look for in your own words. The search works by meaning, not only by exact words."
      )

  defp no_hits("", _result, false),
    do:
      gettext(
        "Write the words you look for. Once a model for embeddings is on, the search works by meaning too."
      )

  defp no_hits(question, result, _meaning?), do: no_hits(question, result)

  defp no_hits(question, %{refused: sentence}) when is_binary(sentence),
    do: gettext("\"{$question}\" was not searched: {$why}", question: question, why: sentence)

  defp no_hits(question, _result),
    do:
      gettext(
        "No note comes close enough to \"{$question}\". A step would go on without memory, and its run would say so.",
        question: question
      )

  # A hit as Find by meaning draws it: how many of the question's words it holds when only the words
  # found it, else its score, how well it answers the question from 0.00 to 1.00
  # (`Search.fuse/2`, not its place); the part of its fused rank each arm gave, in
  # percent (a hit only meaning found is 100/0), and whether it is a weak match.
  defp hit(hit, site_id) do
    found = Map.get(hit, :found)
    weak = Map.get(hit, :weak, false)

    %{
      score: scored(found, hit.score),
      counted?: found != nil,
      label: hit_label(weak, found),
      about: about(found),
      meaning: round(hit.share.meaning * 100),
      words: round(hit.share.words * 100),
      weak: weak,
      title: hit.title,
      passage: List.first(hit.passages) || "",
      also:
        hit
        |> Map.get(:also, [])
        |> Enum.map_join(", ", &(&1.title || gettext("a note with no title"))),
      scope: hit.scope,
      site: if(is_nil(site_id), do: Words.site_name(hit.site_id)),
      path: (hit.note_id && Routes.knowledge_note_path(hit.note_id)) || Routes.knowledge_path()
    }
  end

  defp scored(%{held: held, asked: asked}, _score),
    do: gettext("{$held} of {$asked}", held: held, asked: asked)

  defp scored(nil, score), do: :erlang.float_to_binary(:erlang.float(score), decimals: 2)

  defp hit_label(true, _found), do: gettext("weak match")
  defp hit_label(false, nil), do: gettext("match")
  defp hit_label(false, _found), do: gettext("words")

  defp about(nil),
    do:
      gettext(
        "How well it answers the question, 0.00 to 1.00; the bar is what meaning and exact words each found"
      )

  defp about(%{held: held, asked: asked}),
    do:
      gettext(
        "It holds {$held} of the {$asked} words that count in the question. Small words such as \"for\" are left out.",
        held: held,
        asked: asked
      )

  # "Looked in": the ladder from the step out to the site, each with the hits found there, and
  # then a repository's lessons and the reader's own notes when one was found. No number before a question is answered.
  defp looked(nil), do: Enum.map(@ladder, &{&1, nil, &1 == List.last(@ladder)})

  defp looked(result) do
    counts = Enum.frequencies_by(result.hits, & &1.scope)
    shown = @ladder ++ Enum.filter(@beside, &(Map.get(counts, &1, 0) > 0))
    last = List.last(shown)
    Enum.map(shown, &{&1, Map.get(counts, &1, 0), &1 == last})
  end

  ## Scopes

  @doc "Scopes, narrow to wide: the five rings, a repository's lessons when there are some, and Yours alone, each with its notes; a press filters."
  def scopes(assigns) do
    numbers = ok(assigns.context.numbers)
    by_scope = numbers && ((numbers.notes && numbers.notes.by_scope) || %{})
    assigns = assign(assigns, by_scope: by_scope, picked: assigns.context.filters["scope"])

    ~H"""
    <section class={[card_class(), "p-5"]} data-testid="knowledge-scopes">
      <h2 class={h2()}>{gettext("Scopes, narrow to wide")}</h2>
      <div class={["mt-[3px]", sub()]}>
        {gettext(
          "A search starts at the step and widens only as far as the run may see. Pick a ring to filter the notes."
        )}
      </div>
      <div class="mt-3.5">
        <.ring rings={rings()} by_scope={@by_scope} picked={@picked} />
      </div>
      <button
        :for={scope <- beside(@by_scope, @picked)}
        type="button"
        phx-click="knowledge_scope"
        phx-value-scope={scope}
        aria-pressed={to_string(@picked == Atom.to_string(scope))}
        class={[
          "mt-[9px] flex w-full cursor-pointer items-center gap-[9px] rounded-xl border border-dashed bg-white px-3 py-[9px] text-start text-xs font-bold",
          (@picked == Atom.to_string(scope) && "border-[#5b57d6] text-[#4f4bcc]") ||
            "border-[#dcdbf5] text-[#3a382f]"
        ]}
        data-testid={"knowledge-ring-#{scope}"}
        data-count={@by_scope && Map.get(@by_scope, scope, 0)}
      >
        <Components.glyph name={if(scope == :personal, do: "user", else: "code")} size={14} />
        <span class="flex-auto">
          {Words.scope_name(scope)}
          <span :if={@picked == Atom.to_string(scope)} class="font-semibold text-[#6f6d68]">
            · {gettext("showing")}
          </span>
        </span>
        <.scope_count by_scope={@by_scope} scope={scope} />
      </button>
    </section>
    """
  end

  defp rings, do: @rings

  # Most sites have no lesson of a repository, so its row is there only when one is, or is filtered by.
  defp beside(by_scope, picked) do
    Enum.filter(@beside, fn scope ->
      scope == :personal or picked == Atom.to_string(scope) or
        (is_map(by_scope) and Map.get(by_scope, scope, 0) > 0)
    end)
  end

  attr(:by_scope, :map, required: true)
  attr(:scope, :atom, required: true)

  defp scope_count(assigns) do
    ~H"""
    <Components.count_loading :if={is_nil(@by_scope)} />
    <span :if={@by_scope} class={["text-[11px]", Components.mono_font()]}>
      {Localized.number(Map.get(@by_scope, @scope, 0))}
    </span>
    """
  end

  attr(:rings, :list, required: true)
  attr(:by_scope, :map, required: true)
  attr(:picked, :string, default: nil)

  defp ring(%{rings: [{scope, class} | rest]} = assigns) do
    on? = assigns.picked == Atom.to_string(scope)
    assigns = assign(assigns, scope: scope, class: class, rest: rest, on?: on?)

    ~H"""
    <div class={[
      @class,
      "border",
      (@on? && "border-[#5b57d6]") || "border-[#dcdbf5]"
    ]}>
      <button
        type="button"
        phx-click="knowledge_scope"
        phx-value-scope={@scope}
        aria-pressed={to_string(@on?)}
        class={[
          "flex w-full cursor-pointer items-center justify-between border-0 bg-transparent px-1.5 py-[3px] text-xs font-bold",
          (@on? && "text-[#4f4bcc]") || "text-[#3a382f]"
        ]}
        data-testid={"knowledge-ring-#{@scope}"}
        data-count={@by_scope && Map.get(@by_scope, @scope, 0)}
      >
        <span>
          {Words.scope_name(@scope)}
          <span :if={@on?} class="font-semibold text-[#6f6d68]">· {gettext("showing")}</span>
        </span>
        <.scope_count by_scope={@by_scope} scope={@scope} />
      </button>
      <.ring :if={@rest != []} rings={@rest} by_scope={@by_scope} picked={@picked} />
    </div>
    """
  end

  ## Nothing is overwritten

  @doc """
  Nothing is overwritten: the newest note that replaced another, then the notes it replaced, each
  marked old, so a past run can still show what it read.
  """
  def trail(assigns) do
    trail = assigns.context.trail
    assigns = assign(assigns, notes: ok(trail) || [], loading?: trail.loading != nil)

    ~H"""
    <section class={[card_class(), "p-5"]} data-testid="knowledge-trail">
      <h2 class={h2()}>{gettext("Nothing is overwritten")}</h2>
      <div class={["mt-[3px]", sub()]}>
        {gettext(
          "A note is added and an older one is marked old, so a past run can still show what it read. Press one to open it."
        )}
      </div>
      <div class="mt-3.5 flex flex-col">
        <div :if={@loading?} class="flex flex-col gap-2">
          <span :for={_ <- 1..3} class="mk-skel mk-late block h-9 rounded-lg"></span>
        </div>
        <.link
          :for={{note, index} <- Enum.with_index(@notes)}
          :if={!@loading?}
          navigate={Routes.knowledge_note_path(note.id)}
          class="mk-row flex gap-[11px] rounded-lg px-1 text-inherit no-underline"
          data-testid="knowledge-trail-note"
          data-state={note.state}
        >
          <span class="flex w-3 flex-none flex-col items-center">
            <span class={[
              "mt-1 size-2.5 flex-none rounded-full",
              (index == 0 && "bg-[#1f9d6b]") || "bg-[#cfcdc6]"
            ]}></span>
            <span class={[
              "w-0.5 flex-auto",
              (index < length(@notes) - 1 && "bg-[#e4e2dc]") || "bg-transparent"
            ]}></span>
          </span>
          <span class="block min-w-0 pb-3.5">
            <span class={[
              "block text-[12.5px] font-bold",
              (index == 0 && "text-[#17161a]") || "text-[#6f6d68]"
            ]}>
              {note.title}
            </span>
            <span class={[sub(), "block text-[11.5px]"]}>{trail_line(note, index)}</span>
            <Components.site_label
              :if={is_nil(@context.site_id) && Words.site_name(note.site_id)}
              name={Words.site_name(note.site_id)}
              testid="knowledge-trail-site"
            />
          </span>
        </.link>
        <div
          :if={!@loading? and @notes == []}
          class={[sub(), "rounded-xl border border-dashed border-[#e1dfd8] px-3 py-4 text-center"]}
          data-testid="knowledge-trail-empty"
        >
          {gettext(
            "No note has replaced another yet. When one does, both show here, the older one marked old."
          )}
        </div>
      </div>
    </section>
    """
  end

  defp trail_line(note, 0),
    do:
      gettext("Added {$day} by {$person} · the one search returns",
        day: day(note.inserted_at),
        person: note.added_by_text || gettext("a workflow")
      )

  defp trail_line(%{old_at: %DateTime{} = at, old_reason: why}, _index) when is_binary(why),
    do: gettext("Marked old {$day} · {$why}", day: day(at), why: why)

  defp trail_line(%{old_at: %DateTime{} = at}, _index),
    do: gettext("Marked old {$day} · replaced by a newer note", day: day(at))

  defp trail_line(note, _index),
    do: gettext("Added {$day} · replaced by a newer note", day: day(note.inserted_at))

  defp day(%DateTime{} = at), do: Localized.date(at, :MMMd)

  ## Notes

  @doc "Notes: the count line, the memory and scope chip, the kind filter, the cards, Show 4 more."
  def notes(assigns) do
    filters = assigns.context.filters
    kinds = ok(assigns.context.kinds)
    kind = filters["kind"] || "all"
    per = per(filters)
    total = (kinds && Map.get(kinds, kind, 0)) || nil
    filtered? = Enum.any?(~w(scope mem run), &(filters[&1] not in [nil, ""]))

    assigns =
      assign(assigns,
        kind: kind,
        total: total,
        per: per,
        filtered?: filtered?,
        shown: total && min(per, total),
        more: total && min(4, max(total - per, 0)),
        segments: segments(kinds),
        chip: chip_text(filters, assigns.context[:memory_name]),
        linked: linked(assigns.context[:memory]),
        memory: assigns.context[:memory],
        mem: filters["mem"],
        memory_name: assigns.context[:memory_name]
      )

    ~H"""
    <section class={[card_class(), "p-5"]} id="notes" data-testid="knowledge-notes-section">
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <div class="min-w-0">
          <h2
            id="notes-heading"
            tabindex="-1"
            class={[h2(), "outline-none"]}
            data-testid={(@mem && "knowledge-notes-of") || "knowledge-notes-heading"}
          >
            {(@mem && notes_of(@memory_name)) || gettext("Notes")}
          </h2>
          <div :if={!@mem} class={["mt-[3px]", sub()]} data-testid="knowledge-notes-count">
            {count_line(@shown, @total, @filtered? or @kind != "all")}
          </div>
          <div :if={@mem} class={["mt-[3px] flex flex-wrap items-center gap-x-1.5", sub()]}>
            <span :if={!@linked} data-testid="knowledge-notes-count">
              {count_line(@shown, @total, true)}
            </span>
            <span :if={@linked} data-testid="knowledge-notes-count">
              {gettext("{$pages} · read only, from {$system}",
                pages: Words.pages(@linked.pages),
                system: Systems.label(@linked.system)
              )}
            </span>
            <span aria-hidden="true">·</span>
            <button
              type="button"
              phx-click="knowledge_memory"
              phx-value-id={@mem}
              class="cursor-pointer border-none bg-transparent p-0 font-bold text-[#4f4bcc] hover:underline"
              data-testid="knowledge-notes-show-all"
            >
              {gettext("Show all")}
            </button>
            <.tidy
              :if={!@linked && @context.may.memory? && @memory}
              id={@mem}
              memory={@memory}
              reading?={@context[:tidying] == @mem}
            />
          </div>
        </div>
        <div class="flex flex-wrap items-center gap-2">
          <button
            :if={@filtered?}
            type="button"
            phx-click="knowledge_clear"
            class={[b2(), "h-[30px] border-[#c3c1f0] bg-[#f2f1fc] text-[#4f4bcc]"]}
            data-testid="knowledge-filter-clear"
          >
            {gettext("{$name} only", name: @chip)}
            <Components.glyph name="x" size={12} stroke="2.2" />
          </button>
          <Components.segmented
            :if={!@linked}
            options={@segments}
            value={@kind}
            event="knowledge_kind"
            param="kind"
            label={gettext("Kind of note")}
            testid="knowledge-kinds"
          />
        </div>
      </div>
      <.live_component
        :if={!@linked}
        module={MishkaGervaz.Table.Web.Live}
        id={table_id("knowledge-notes-table", @context)}
        resource={MishkaAutomation.KnowledgeNote}
        current_user={@context.actor}
        url_state={@context.notes_state}
      />
      <div :if={@linked && @mem} class="mt-3.5 flex flex-col gap-2.5">
        <div
          class="flex items-start gap-2.5 rounded-xl border border-[#e4e2f7] bg-[#faf9ff] px-3.5 py-3"
          data-testid="knowledge-notes-linked"
        >
          <span class="flex size-[30px] flex-none items-center justify-center rounded-[9px] bg-[#f2f1fc] text-[#4f4bcc]">
            <Components.glyph name="lock" size={14} />
          </span>
          <span class="min-w-0">
            <span class="block text-[13px] font-bold text-[#17161a]">
              {gettext("Read only · searched where they are in {$system}",
                system: Systems.label(@linked.system)
              )}
            </span>
            <span class={["block", sub()]}>{linked_text(@linked)}</span>
          </span>
        </div>
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={"knowledge-memory-pages-" <> @mem}
          resource={MishkaAutomation.KnowledgeItem}
          view={:memory_pages}
          current_user={@context.actor}
          fixed_filters={%{memory: @mem}}
        />
      </div>
      <div
        :if={!@linked && @more && @more > 0 && @per < NoteForm.max_page()}
        class="mt-3.5 flex items-center justify-center gap-2.5"
      >
        <button
          type="button"
          phx-click="knowledge_more"
          class={[b2(), "h-9 phx-click-loading:opacity-60"]}
          data-testid="knowledge-notes-more"
        >
          {gettext("Show {$count} more", count: @more)}
        </button>
      </div>
      <div
        :if={!@linked && @total && @total > @per && @per >= NoteForm.max_page()}
        class={[sub(), "mt-3.5 text-center"]}
        data-testid="knowledge-notes-end"
      >
        {gettext(
          "These are the notes you can page through here. For the other {$rest}, use the search above.",
          rest: Localized.number(@total - @per)
        )}
      </div>
    </section>
    """
  end

  # "Clean what is here" beside a memory's notes, and what came of it (`MishkaAutomation.Knowledge.Tidy`).
  attr(:id, :string, required: true)
  attr(:memory, :map, required: true)
  attr(:reading?, :boolean, required: true)

  defp tidy(%{memory: %{tidy: tidy}} = assigns) when tidy != nil do
    ~H"""
    <span aria-hidden="true">·</span>
    <span role="status" data-testid="knowledge-tidy-running">
      {if @memory.tidy == :undo, do: gettext("Undoing the cleaning…"), else: gettext("Cleaning…")}
    </span>
    """
  end

  defp tidy(assigns) do
    ~H"""
    <span aria-hidden="true">·</span>
    <span :if={said = tidied(@memory.tidied)} data-testid="knowledge-tidied">{said}</span>
    <button
      :for={{event, testid, label} <- tidy_buttons(@memory.tidied, @reading?)}
      type="button"
      phx-click={event}
      phx-value-id={@id}
      disabled={@reading?}
      class="cursor-pointer border-none bg-transparent p-0 font-bold text-[#4f4bcc] hover:underline disabled:cursor-wait disabled:opacity-60"
      data-testid={testid}
    >
      {label}
    </button>
    """
  end

  defp tidy_buttons(tidied, reading?) do
    undo = {"knowledge_undo_clean", "knowledge-tidy-undo", gettext("Undo")}

    clean =
      {"knowledge_clean", "knowledge-tidy-clean",
       if(reading?, do: gettext("Reading its notes…"), else: gettext("Clean what is here"))}

    if undoable?(tidied), do: [undo, clean], else: [clean]
  end

  defp undoable?(%{"changed" => changed} = tidied) when changed > 0,
    do: not is_map_key(tidied, "undone")

  defp undoable?(_tidied), do: false

  defp tidied(%{"sentence" => sentence}), do: sentence

  defp tidied(%{"undone" => undone}),
    do:
      ngettext("{$count} note is as it was", "{$count} notes are as they were", undone,
        count: undone
      )

  defp tidied(%{"changed" => changed}),
    do: ngettext("{$count} note cleaned", "{$count} notes cleaned", changed, count: changed)

  defp tidied(_none), do: nil

  defp linked(%{system: %{linked: true}} = memory), do: memory
  defp linked(_memory), do: nil

  @doc """
  The Notes list's heading while a memory's card is pressed: "Notes in Blog check", or "Notes in
  this memory" while its name is read.
  """
  @spec notes_of(String.t() | nil) :: String.t()
  def notes_of(name) when is_binary(name) and name != "",
    do: gettext("Notes in {$name}", name: name)

  def notes_of(_name), do: gettext("Notes in this memory")

  @doc """
  The Notes list's words for a memory of a linked system, which keeps no notes: "This memory reads
  Mishka Document. Its 318 pages are searched where they are, and are not listed as notes."
  """
  @spec linked_text(%{system: map(), pages: non_neg_integer() | nil}) :: String.t()
  def linked_text(%{system: system, pages: pages}) when is_integer(pages) and pages > 0,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{This memory reads {$system}. Its 1 page is searched where it is, and is not listed as a note.}}\n* {{This memory reads {$system}. Its {$count} pages are searched where they are, and are not listed as notes.}}",
        count: pages,
        system: Systems.label(system)
      )

  def linked_text(%{system: system}),
    do:
      gettext(
        "This memory reads {$system}. Its pages are searched where they are, once they are indexed, and are not listed as notes.",
        system: Systems.label(system)
      )

  @doc "How many notes the cards show at once from the address's `per`: 8, then 4 more at a time, at most 48."
  @spec per(map()) :: pos_integer()
  def per(filters) do
    case Integer.parse(filters["per"] || "") do
      {per, ""} when per >= 8 -> min(per, NoteForm.max_page())
      _other -> 8
    end
  end

  @doc """
  The Notes' count line: "Showing 8 of 5,882 · newest first", or with a filter "Showing 8 of 12
  that match".
  """
  @spec count_line(non_neg_integer() | nil, non_neg_integer() | nil, boolean()) :: String.t()
  def count_line(nil, _total, _filtered?), do: gettext("Counting the notes…")

  def count_line(shown, total, true),
    do:
      gettext("Showing {$shown} of {$total} that match",
        shown: shown,
        total: Localized.number(total || 0)
      )

  def count_line(shown, total, false),
    do:
      gettext("Showing {$shown} of {$total} · newest first",
        shown: shown,
        total: Localized.number(total || 0)
      )

  defp segments(kinds) do
    counts = kinds || %{}

    [
      %{value: "all", label: gettext("All")},
      %{value: "art", label: gettext("Articles"), count: counts["art"]},
      %{value: "chat", label: gettext("Chat"), count: counts["chat"]},
      %{value: "file", label: gettext("Files"), count: counts["file"]},
      %{value: "les", label: gettext("Lessons"), count: counts["les"]}
    ]
  end

  defp chip_text(filters, memory_name) do
    scope =
      Enum.find_value(MishkaAutomation.Knowledge.NoteScope.scopes(), fn scope ->
        Atom.to_string(scope) == filters["scope"] && Words.scope_name(scope)
      end)

    run = filters["run"] not in [nil, ""] && gettext("What one run read")

    [memory_name, scope, run] |> Enum.reject(&(&1 in [nil, false, ""])) |> Enum.join(" · ")
  end

  # A lesson is one site's own on Checks and learning.
  defp lessons(%{site_id: site_id, actor: actor}) do
    case is_binary(site_id) and Section.opens?(actor) do
      true -> [navigate: Routes.checks_path(tab: "lessons")]
      false -> [patch: Routes.knowledge_path(kind: "les")]
    end
  end

  ## Asking to be shared wider

  @doc """
  Asking to be shared wider (#235): the open share requests the person may read
  (`MishkaAutomation.KnowledgeShareRequest`'s `:knowledge_share_requests` table, live), their
  count, and Lessons, which opens them on Checks and learning, or the notes of that kind for who may not
  open that page or has no one site picked.
  """
  def share(assigns) do
    numbers = ok(assigns.context.numbers)
    waiting = numbers && numbers.notes && numbers.notes.waiting
    assigns = assign(assigns, waiting: waiting)

    ~H"""
    <section class={[card_class(), "p-5"]} id="share" data-testid="knowledge-share-section">
      <div class="flex items-center justify-between gap-2.5">
        <div>
          <h2 class={h2()}>{gettext("Asking to be shared wider")}</h2>
          <div class={["mt-[3px]", sub()]}>
            {gettext(
              "Shared or learned memory changes what other runs read, so a person approves it and picks how far it reaches."
            )}
          </div>
        </div>
        <span class="inline-flex flex-none items-center gap-2.5">
          <.link
            {lessons(@context)}
            class="text-xs font-bold text-[#4f4bcc] no-underline"
            data-testid="knowledge-share-lessons"
          >
            {gettext("Lessons")}
          </.link>
          <span
            :if={@waiting}
            class={[
              "inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-[11px] font-bold",
              (@waiting > 0 && "bg-[#fdf3dc] text-[#8a5a00]") || "bg-[#edf7f1] text-[#177a53]"
            ]}
            data-testid="knowledge-share-count"
            data-count={@waiting}
          >
            {waiting_text(@waiting)}
          </span>
        </span>
      </div>
      <div class="mt-3">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={table_id("knowledge-share-table", @context)}
          resource={MishkaAutomation.KnowledgeShareRequest}
          current_user={@context.actor}
        />
      </div>
    </section>
    """
  end

  defp waiting_text(0), do: gettext("all decided")

  defp waiting_text(count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 waiting}}\n* {{{$count} waiting}}",
        count: count
      )

  ## Read by runs today

  @doc "Read by runs today: the searches run steps made today, live, and how many notes they read."
  def reads(assigns) do
    numbers = ok(assigns.context.numbers)
    assigns = assign(assigns, reads: numbers && numbers[:reads], held?: assigns.context.live_held)

    ~H"""
    <section class={[card_class(), "p-5"]} data-testid="knowledge-reads-section">
      <div class="flex items-center justify-between gap-2.5">
        <div>
          <h2 class={h2()}>{gettext("Read by runs today")}</h2>
          <div class={["mt-[3px]", sub()]}>
            {gettext("Only a step that asks for memory gets it. What it read is kept with the run.")}
          </div>
        </div>
        <span
          class={[
            "inline-flex flex-none items-center gap-1.5 rounded-full px-2.5 py-1 text-[11px] font-bold",
            (@held? && "bg-[#fdf3dc] text-[#8a5a00]") || "bg-[#edf7f1] text-[#177a53]"
          ]}
          data-testid="knowledge-reads-count"
        >
          <span class={[
            "size-1.5 rounded-full",
            (@held? && "bg-[#8a5a00]") || "bg-[#177a53] mk-pulse-g"
          ]}></span>
          {reads_text(@reads)}
        </span>
      </div>
      <div class="mt-3">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={table_id("knowledge-reads-table", @context)}
          resource={MishkaAutomation.KnowledgeSearch}
          current_user={@context.actor}
        />
      </div>
      <div class="mt-3.5 flex items-start gap-2.5 rounded-xl border border-[#cfe9dc] bg-[#edf7f1] px-[13px] py-[11px] text-xs font-semibold text-[#177a53]">
        <Components.glyph name="shield" size={16} />
        <span>
          {(@context.site_id &&
              gettext(
                "A user of another site cannot find these notes. Search is filtered by site before it ranks anything."
              )) ||
            gettext(
              "Each run reads the notes of its own site alone. Search is filtered by site before it ranks anything."
            )}
        </span>
      </div>
    </section>
    """
  end

  defp reads_text(nil), do: gettext("reads")

  defp reads_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 read}}\n* {{{$count} reads}}",
        count: count
      )

  ## Shared

  defp ok(%Phoenix.LiveView.AsyncResult{ok?: true, result: result}), do: result
  defp ok(_async), do: nil

  defp h2, do: [@h2, Components.space_font()]
  defp sub, do: @sub
  defp lbl, do: @lbl
  defp chip, do: @chip
  defp b2, do: @b2
end
