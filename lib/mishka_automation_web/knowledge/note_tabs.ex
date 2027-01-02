# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Knowledge.NoteTabs do
  @moduledoc """
  The page of one note (#234, design board Note): the banner its state shows, its four numbers,
  and its four tabs, each a `:tab` part of `automation.knowledge.note`
  (`MishkaAutomation.Hooks.KnowledgePage.note_tabs/0`):

    * `text/1`: what was kept, about it, and its pieces: a gervaz table on a stream for a note of
      the built-in system (`MishkaAutomationWeb.Templates.KnowledgeNotePieces`, each piece done,
      embedding or full text), the pieces a plugin's store reads back for one of a store, and the
      site's model for embeddings under them, with Open Settings;
    * `versions/1`: every version, each opening its drawer, and the notes that replaced it;
    * `runs/1`: the latest reads, Read or Not allowed, each opening its run;
    * `sharing/1`: "Who can find it", with Ask to share it wider, and its history, its share
      requests among it (#235).

  Each tab is given the note as `record` and the page's `context`, whose `blocks` holds the
  tab's own read (`MishkaAutomation.Knowledge.NotePage`) as an async result, read when the tab
  opens.

  ## Test ids

  `knowledge-note-lesson` with `knowledge-note-lesson-open`,
  `knowledge-note-banner`, `knowledge-note-number-<key>`, `knowledge-note-kept`,
  `knowledge-note-facts`, `knowledge-note-left-out`, `knowledge-note-left-out-row`, `knowledge-note-keep-this`, `knowledge-note-piece`, `knowledge-note-pieces-empty`,
  `knowledge-note-pieces-model`, `knowledge-note-pieces-settings`,
  `knowledge-note-version`, `knowledge-note-replaced-by`, `knowledge-note-edit-version`,
  `knowledge-note-read`, `knowledge-note-reads-empty`, `knowledge-note-who`,
  `knowledge-note-history` (`data-kind`), `knowledge-note-share-ask`, `knowledge-note-take-back`,
  `knowledge-note-banner-approve`, `knowledge-note-banner-narrow`, `knowledge-note-banner-only-me`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.{Capture, Embedder, LeftOut, NoteForm, Share, Spaces}
  alias MishkaAutomation.Learning.Lessons
  alias MishkaAutomation.Spend.Words, as: CostWords
  alias MishkaAutomationWeb.Checks.Section
  alias MishkaAutomationWeb.{Components, PersonLink, Routes}
  alias MishkaAutomationWeb.Knowledge.{Sections, Words}
  alias MishkaAutomationWeb.Run.Words, as: RunWords
  alias MishkaAutomationWeb.Trust.When
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView.{AsyncResult, JS}

  @h2 "m-0 text-[15px] font-semibold tracking-[-0.01em] text-[#17161a]"
  @sub "text-[12.5px] font-medium leading-[1.5] text-[#6f6d68]"
  @th "grid gap-3 border-b border-[#ecebe6] bg-[#faf9f6] px-5 py-2 text-[10.5px] font-bold uppercase tracking-[0.06em] text-[#8a877f]"
  @tr "mk-row relative grid gap-3 border-b border-[#f0efea] px-5 py-[11px] text-[12.5px] last:border-b-0"
  @b2 "mk-b2 inline-flex h-8 cursor-pointer items-center justify-center gap-1.5 rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-[12.5px] font-bold text-[#3a382f]"
  @pills %{
    ok: "bg-[#edf7f1] text-[#177a53]",
    no: "bg-[#fbeef1] text-[#a23a52]",
    mute: "bg-[#f2f1ec] text-[#5c5a54]"
  }

  ## A lesson

  @doc """
  The line over a note that is a lesson: its trial, and what changed since, are on Checks and learning,
  which opens it there. Nothing for another note, for a lesson that stands on none of the tabs `user` has
  there, and for who may not open that page. `share` is the note's open request.
  """
  attr(:note, :map, required: true)
  attr(:share, :map, default: nil)
  attr(:user, :map, required: true)

  def lesson(assigns) do
    assigns = assign(assigns, :tab, lesson_tab(assigns.note, assigns.share, assigns.user))

    ~H"""
    <section
      :if={@tab}
      class="flex flex-wrap items-center gap-x-4 gap-y-2.5 rounded-2xl border border-[#dcdbf5] bg-[#f7f7fe] px-[18px] py-3"
      data-testid="knowledge-note-lesson"
    >
      <p class="m-0 min-w-0 flex-[1_1_380px] text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
        {gettext(
          "This note is a lesson. Why it was proposed, its trial and what changed since are on Checks and learning."
        )}
      </p>
      <.link
        navigate={Routes.checks_path(tab: "lessons", lessons: @tab, lesson: @note.id)}
        class={[b2(), "no-underline max-[640px]:h-11"]}
        data-testid="knowledge-note-lesson-open"
      >
        {gettext("Open the lesson")}
      </.link>
    </section>
    """
  end

  defp lesson_tab(%{kind: :lesson} = note, share, user) do
    tab =
      case {share, note.state} do
        {%{}, _waits} -> :proposed
        {nil, :fresh} -> :active
        {nil, :old} -> :retired
        _dismissed -> nil
      end

    if tab in Lessons.tabs(user) and Section.opens?(user), do: Atom.to_string(tab)
  end

  defp lesson_tab(_note, _share, _user), do: nil

  ## Banner and numbers

  @doc """
  The banner over the numbers: Marked old, Archived or It waits for a person, each with its
  button; a fresh note has none. A held note's says who kept it and why, and that no search finds
  it until a person approves it; a person who may share notes gets Approve and Keep narrow on its
  open request (`share`), anyone else a link to the requests. The owner of a personal one
  (`mine?`) has "Only me", their own choice being enough. One nobody is asked about (its request
  was kept narrow or taken back) offers the choice again: "Ask to share it wider", when the page
  has that button (`may_ask?`).
  """
  attr(:note, :map, required: true)
  attr(:share, :map, default: nil)
  attr(:decides?, :boolean, default: false)
  attr(:mine?, :boolean, default: false)
  attr(:may_ask?, :boolean, default: false)

  def banner(assigns) do
    assigns = assign(assigns, :banner, banner_for(assigns.note, assigns))

    ~H"""
    <section
      :if={@banner}
      class={[
        "mk-in flex flex-wrap items-center gap-3 rounded-2xl border px-[18px] py-3.5",
        @banner.frame
      ]}
      data-testid="knowledge-note-banner"
      data-state={@note.state}
    >
      <span class={[
        "flex size-9 flex-none items-center justify-center rounded-[10px]",
        @banner.tile
      ]}>
        <Components.glyph name={@banner.icon} size={18} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {@banner.title}
        </div>
        <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {@banner.text}
        </div>
      </div>
      <.link
        :if={@banner[:navigate]}
        navigate={@banner.navigate}
        class={[b2(), "no-underline"]}
        data-testid="knowledge-note-banner-link"
      >
        {@banner.button}
      </.link>
      <button
        :if={@banner[:event]}
        type="button"
        class={b2()}
        phx-click={"head_" <> @banner.event}
        data-testid="knowledge-note-banner-button"
      >
        {@banner.button}
      </button>
      <button
        :if={@banner[:mine?]}
        type="button"
        class={[b2(), "border-[#c3c1f0] bg-[#f2f1fc] text-[#4f4bcc]"]}
        phx-click="knowledge_only_me"
        data-testid="knowledge-note-banner-only-me"
      >
        {gettext("Only me")}
      </button>
      <button
        :if={@banner[:request_id]}
        type="button"
        class={[b2(), "border-[#cfe9dc] bg-[#edf7f1] text-[#177a53]"]}
        phx-click="knowledge_share_approve"
        phx-value-id={@banner.request_id}
        data-testid="knowledge-note-banner-approve"
      >
        {gettext("Approve")}
      </button>
      <button
        :if={@banner[:request_id]}
        type="button"
        class={b2()}
        phx-click="knowledge_share_narrow"
        phx-value-id={@banner.request_id}
        data-testid="knowledge-note-banner-narrow"
      >
        {gettext("Keep narrow")}
      </button>
    </section>
    """
  end

  defp banner_for(%{state: :needs_approval} = note, page) do
    held = %{
      frame: "border-[#f3e2b8] bg-[#fdf8ec]",
      tile: "bg-[#fdf3dc] text-[#8a5a00]",
      icon: "user",
      title: gettext("It waits for a person"),
      text: held_text(note, page),
      mine?: page.mine?
    }

    case page do
      %{share: %{id: id}, decides?: true} ->
        Map.put(held, :request_id, id)

      %{share: %{}} ->
        Map.merge(held, %{
          button: gettext("Open the requests"),
          navigate: Routes.knowledge_path() <> "#share"
        })

      %{may_ask?: true} ->
        Map.merge(held, %{button: gettext("Ask to share it wider"), event: "share"})

      _nobody_asked ->
        held
    end
  end

  defp banner_for(note, _page), do: banner_for(note)

  # The truth of a held note: who kept it, why it waits, and that search finds it nowhere yet.
  defp held_text(note, page) do
    waits = held_words(note, page)

    kept =
      case note.held_reason do
        why when is_binary(why) and why != "" ->
          gettext("Kept by {$who}: {$why}", who: Words.kept_by(note), why: why)

        _none ->
          gettext("Kept by {$who}.", who: Words.kept_by(note))
      end

    kept <> " " <> waits
  end

  defp held_words(_note, %{mine?: true, share: nil}),
    do:
      gettext(
        "No search finds it yet, and nobody is asked about it. Say who it is for: with Only me your own searches find it."
      )

  defp held_words(_note, %{mine?: true}),
    do:
      gettext(
        "No search finds it yet. With Only me your own searches find it; a person who may share notes picks anything wider."
      )

  defp held_words(_note, %{share: nil}),
    do:
      gettext(
        "No search finds it yet, and nobody is asked about it. Ask to share it, and a person who may share notes decides."
      )

  defp held_words(note, _page),
    do:
      gettext(
        "No search finds it yet, not even its own {$scope}. A person who may share notes approves it and picks how far it reaches.",
        scope: note.scope |> Words.scope_name() |> String.downcase()
      )

  defp banner_for(%{state: :old}),
    do: %{
      frame: "border-[#ecebe6] bg-[#faf9f6]",
      tile: "bg-[#f2f1ec] text-[#5c5a54]",
      icon: "history",
      title: gettext("Marked old"),
      text:
        gettext(
          "Search no longer returns it. Past runs still show it. A newer note may have replaced it: see Versions."
        ),
      button: gettext("Mark it fresh"),
      event: "fresh"
    }

  defp banner_for(%{state: :archived}),
    do: %{
      frame: "border-[#ecebe6] bg-[#faf9f6]",
      tile: "bg-[#f2f1ec] text-[#5c5a54]",
      icon: "trash",
      title: gettext("Archived"),
      text: gettext("It is out of Knowledge and out of search. It is deleted after 90 days."),
      button: gettext("Bring it back"),
      event: "back"
    }

  defp banner_for(_note), do: nil

  @doc "The four numbers: Read in, Found, Pieces and Usual place."
  attr(:note, :map, required: true)
  attr(:numbers, AsyncResult, required: true)

  def tiles(assigns) do
    numbers = ok(assigns.numbers)
    assigns = assign(assigns, tiles: tiles_of(assigns.note, numbers), read?: numbers != nil)

    ~H"""
    <div
      class="grid grid-cols-4 gap-3.5 max-[900px]:grid-cols-2"
      data-testid="knowledge-note-numbers"
    >
      <div
        :for={tile <- @tiles}
        class={[Sections.card_class(), "px-4 py-3.5 leading-[1.45]"]}
        data-testid={"knowledge-note-number-" <> tile.key}
      >
        <div class="text-[10.5px] font-bold text-[#6f6d68]">
          {tile.label}
        </div>
        <div class={[
          "mt-1 h-[27px] overflow-hidden text-[22px] font-semibold tracking-[-0.02em] text-[#17161a]",
          Components.space_font()
        ]}>
          <span :if={@read? or tile.ready?} class="mk-tick" id={"note-tick-#{tile.key}-#{tile.value}"}>
            {tile.value}
          </span>
          <span :if={!@read? and !tile.ready?} class="mk-skel mk-late block h-5 w-12 rounded-md"></span>
        </div>
        <div class="mt-0.5 text-[11.5px] font-medium text-[#6f6d68]">{tile.note}</div>
      </div>
    </div>
    """
  end

  defp tiles_of(note, numbers) do
    quiet? = note.state in [:old, :archived]
    runs = note.runs_read_month || 0
    found = if quiet?, do: 0, else: Enum.sum(note.finds || [])

    [
      %{
        key: "read_in",
        label: gettext("Read in"),
        value: gettext(".input {$n :number}\n.match $n\none {{1 run}}\n* {{{$n} runs}}", n: runs),
        note: gettext("this month"),
        ready?: true
      },
      %{
        key: "found",
        label: gettext("Found"),
        value:
          gettext(".input {$n :number}\n.match $n\none {{1 time}}\n* {{{$n} times}}", n: found),
        note: gettext("in 14 days"),
        ready?: true
      },
      %{
        key: "pieces",
        label: gettext("Pieces"),
        value: Localized.number((numbers && numbers.pieces) || 0),
        note: numbers && pieces_note(numbers),
        ready?: false
      },
      %{
        key: "place",
        label: gettext("Usual place"),
        value: place(numbers && numbers.place),
        note: gettext("in the results"),
        ready?: false
      }
    ]
  end

  @doc """
  The words under Pieces: "being cut again", "none yet", "all embedded", "3 wait to be embedded"
  or, while the site embeds nothing, "full text only".
  """
  @spec pieces_note(map() | nil) :: String.t()
  def pieces_note(%{item: :indexing}), do: gettext("being cut again")
  def pieces_note(%{pieces: 0}), do: gettext("none yet")
  def pieces_note(%{embedded: nil}), do: gettext("full text only")

  def pieces_note(%{pieces: pieces, embedded: embedded}) when embedded >= pieces,
    do: gettext("all embedded")

  def pieces_note(%{pieces: pieces, embedded: embedded}),
    do:
      gettext(
        ".input {$n :number}\n.match $n\none {{1 waits to be embedded}}\n* {{{$n} wait to be embedded}}",
        n: pieces - embedded
      )

  def pieces_note(_numbers), do: gettext("full text only")

  @doc "A place among the results in words: 1st, 2nd, 3rd, 4th…, or n/a."
  @spec place(pos_integer() | nil) :: String.t()
  def place(nil), do: gettext("n/a")
  def place(1), do: gettext("1st")
  def place(2), do: gettext("2nd")
  def place(3), do: gettext("3rd")
  def place(n), do: gettext("{$n}th", n: n)

  ## Text

  @shown_text 2_000

  # The summary, else the note's own text (a held note's too), else a word to write one.
  defp kept_text(%{summary: summary}) when is_binary(summary) and summary != "", do: summary

  defp kept_text(%{current_version: %{text: text}}) when is_binary(text) and text != "",
    do: first_part(text)

  defp kept_text(_note), do: gettext("No summary was kept yet. Edit the note to write one.")

  # What the note says beside its summary: its text, less the summary when it opens with it. Nil
  # when there is no more, and when the text already stands in the summary's place.
  defp rest_text(%{summary: summary, current_version: %{text: text}})
       when is_binary(summary) and summary != "" and is_binary(text) do
    # A first line keeps the spaces it starts with: they say a list stands inside another.
    case text
         |> String.trim()
         |> String.replace_prefix(String.trim(summary), "")
         |> String.replace(~r/\A(?:\s*\n|[ \t]+)/, "")
         |> String.trim_trailing() do
      "" -> nil
      rest -> first_part(rest)
    end
  end

  defp rest_text(_note), do: nil

  defp first_part(text) do
    case String.length(text) > @shown_text do
      true -> String.slice(text, 0, @shown_text) <> "…"
      false -> text
    end
  end

  defp left_out_rows(%{current_version: %{left_out: [_one | _more] = left_out}}),
    do: Enum.with_index(left_out)

  defp left_out_rows(_note), do: []

  attr(:rows, :list, required: true)
  attr(:may_write?, :boolean, default: false)

  # What the cleaners took out, closed until it is asked for: each with its reason, and the press that brings it back.
  defp left_out(assigns) do
    ~H"""
    <details
      id="knowledge-note-left-out"
      class="group border-t border-[#f0efea]"
      phx-mounted={JS.ignore_attributes(["open"])}
      data-testid="knowledge-note-left-out"
    >
      <summary class="flex cursor-pointer list-none flex-wrap items-center gap-x-2 gap-y-1 px-5 py-[11px] text-[12.5px] text-[#5c5a54]">
        <span class="min-w-0 flex-auto font-medium">{left_out_text(@rows)}</span>
        <span class="font-bold text-[#4f4bcc] group-open:hidden">{gettext("See them")}</span>
        <span class="hidden font-bold text-[#4f4bcc] group-open:inline">{gettext("Hide them")}</span>
      </summary>
      <div class="max-h-[420px] overflow-y-auto border-t border-[#f0efea]">
        <div
          :for={{row, index} <- @rows}
          class="flex items-start gap-3 border-b border-[#f0efea] px-5 py-[11px] last:border-b-0"
          data-testid="knowledge-note-left-out-row"
          data-by={row["by"]}
        >
          <span class="min-w-0 flex-auto">
            <span class="line-clamp-4 whitespace-pre-line break-words text-[12.5px] font-medium text-[#3a382f]">{row[
              "text"
            ]}</span>
            <span class="mt-0.5 block text-[11.5px] text-[#6f6d68]">{LeftOut.why(row["why"])}</span>
          </span>
          <span :if={row["back"]} class={pill(:ok)}>{gettext("Kept")}</span>
          <button
            :if={@may_write? and !row["back"]}
            type="button"
            phx-click={JS.push("knowledge_keep_left_out", value: %{index: index})}
            class={[b2(), "flex-none phx-click-loading:cursor-wait phx-click-loading:opacity-60"]}
            data-testid="knowledge-note-keep-this"
          >
            {gettext("Keep this one")}
          </button>
        </div>
      </div>
    </details>
    """
  end

  defp left_out_text(rows) do
    whys =
      rows
      |> Enum.reject(fn {row, _index} -> row["back"] end)
      |> Enum.frequencies_by(fn {row, _index} -> row["why"] end)

    Capture.left_out_text(whys)
  end

  @doc "The Text tab: what was kept, about it, and its pieces."
  def text(assigns) do
    note = assigns.record

    assigns =
      assign(assigns,
        note: note,
        rest: rest_text(note),
        left_out: left_out_rows(note),
        written: (ok(assigns.context.numbers) || %{})[:written],
        pieces: assigns.context.blocks[:pieces],
        space: Spaces.live(note.site_id),
        viewer: assigns.context.actor
      )

    ~H"""
    <div class="grid grid-cols-12 items-start gap-4" data-testid="knowledge-note-text">
      <section class={[Sections.card_class(), "col-span-7 overflow-hidden max-[900px]:col-span-12"]}>
        <.card_head
          title={gettext("What was kept")}
          sub={gettext("The summary is what a search shows and what a step reads first.")}
        />
        <div
          class="whitespace-pre-wrap [overflow-wrap:anywhere] px-5 pb-4 text-[13px] font-medium leading-[1.65] text-[#3a382f]"
          data-testid="knowledge-note-kept"
          phx-no-format
        >{kept_text(@note)}</div>
        <div
          :if={@rest}
          class="whitespace-pre-wrap [overflow-wrap:anywhere] border-t border-[#f0efea] px-5 py-4 text-[13px] font-medium leading-[1.65] text-[#3a382f]"
          data-testid="knowledge-note-rest"
          phx-no-format
        >{@rest}</div>
        <.left_out
          :if={@left_out != []}
          rows={@left_out}
          may_write?={@context[:may_write?] && @note.state != :archived}
        />
      </section>
      <section class={[Sections.card_class(), "col-span-5 overflow-hidden max-[900px]:col-span-12"]}>
        <.card_head title={gettext("About it")} />
        <div class="px-5 pb-3.5" data-testid="knowledge-note-facts">
          <.fact
            label={gettext("Source")}
            value={Words.source(@note)}
            navigate={source_path(@note)}
          />
          <.fact label={gettext("Kind")} value={Words.kind(@note.kind).label} />
          <.fact
            :if={@note.language}
            label={gettext("Language")}
            value={@note.language}
          />
          <.fact
            :if={dated(@note)}
            label={gettext("Dated")}
            value={
              gettext("{$day}, read {$read}",
                day: Localized.date(dated(@note), :yMMMd),
                read: day(@note.current_version.inserted_at)
              )
            }
          />
          <.fact label={gettext("Tags")} value={tags(@note.tags)} />
          <.fact :if={@written} label={gettext("Written by")} value={written(@written, @note)} />
          <.fact
            label={gettext("Memory")}
            value={memory_line(@note.memory)}
            navigate={Routes.knowledge_path(mem: @note.memory_id)}
          />
          <.fact label={gettext("Scope")} value={Words.scope_line(@note)} />
          <.fact
            label={gettext("Added by")}
            value={Words.kept_by(@note)}
            navigate={added_by_path(@note, @viewer)}
          />
          <.fact label={gettext("Added")} value={day(@note.inserted_at)} />
        </div>
      </section>
      <section
        class={[Sections.card_class(), "col-span-12 overflow-hidden"]}
        data-testid="knowledge-note-pieces"
      >
        <.card_head
          title={gettext("Its pieces")}
          sub={
            gettext(
              "A note is cut into pieces, and each piece is embedded so a search can find it by meaning."
            )
          }
        />
        <.live_component
          :if={ok(@pieces) == :table}
          module={MishkaGervaz.Table.Web.Live}
          id={pieces_table(@note)}
          resource={MishkaAutomation.KnowledgePiece}
          current_user={@context.actor}
          fixed_filters={%{note: @note.id}}
        />
        <div :if={ok(@pieces) != :table}>
          <div class={[th(), "grid-cols-[70px_minmax(0,1fr)_100px_130px]"]}>
            <span>{gettext("Piece")}</span>
            <span>{gettext("First words")}</span>
            <span class="text-right">{gettext("Size")}</span>
            <span>{gettext("Embedded")}</span>
          </div>
          <.skeleton :if={loading?(@pieces)} />
          <div
            :for={piece <- stored(@pieces)}
            class={[tr(), "grid-cols-[70px_minmax(0,1fr)_100px_130px]"]}
            data-testid="knowledge-note-piece"
            data-state="store"
          >
            <span class={["font-semibold text-[#17161a]", Components.mono_font()]}>
              #{piece.place + 1}
            </span>
            <span class="truncate font-medium text-[#3a382f]">{first_words(piece.text)}</span>
            <span class={["text-right text-[#5c5a54]", Components.mono_font()]}>
              {gettext("{$n} tokens", n: piece.tokens)}
            </span>
            <span>
              <span class={pill(:mute)}>{gettext("in its store")}</span>
            </span>
          </div>
          <.empty
            :if={ok(@pieces) == []}
            title={gettext("No pieces yet")}
            text={pieces_empty(@note)}
            testid="knowledge-note-pieces-empty"
          />
        </div>
        <div
          class={[
            "flex flex-wrap items-center gap-x-2 gap-y-1 border-t border-[#f0efea] px-5 py-[11px] text-[11.5px]",
            sub()
          ]}
          data-testid="knowledge-note-pieces-model"
        >
          <span class="min-w-0 flex-auto">{model_line(@space)}</span>
          <.link
            navigate={Routes.settings_path("knowledge")}
            class="font-bold text-[#4f4bcc] no-underline hover:underline"
            data-testid="knowledge-note-pieces-settings"
          >
            {gettext("Open Settings")}
          </.link>
        </div>
      </section>
    </div>
    """
  end

  @doc """
  Who wrote a captured note's summary and tags, with the model and, for who reads usage, what the
  question cost: "Summary and tags by claude-haiku, $0.0002, Oct 2 at 07:15", or "no price" where none is
  known. A note edited since says so.
  """
  @spec written(map(), map()) :: String.t()
  def written(written, %{version_number: number}) when is_integer(number) and number > 1,
    do: gettext("{$written}, edited since", written: written(written))

  def written(written, _note), do: written(written)

  defp written(%{by: :first_lines}), do: gettext("Its first lines, no model wrote a summary")

  defp written(%{by: :model, wrote: wrote} = written) do
    model = written.model || gettext("a model")

    by =
      case wrote do
        [:summary, :tags] -> gettext("Summary and tags by {$model}", model: model)
        [:summary] -> gettext("Summary by {$model}", model: model)
        [:tags] -> gettext("Tags by {$model}", model: model)
      end

    cost =
      case written do
        %{model: model, cost: cost, unpriced: unpriced} when is_binary(model) ->
          CostWords.cost(Decimal.new(cost || "0"), unpriced, 4)

        _not_kept ->
          nil
      end

    [by, cost, written[:at] && RunWords.clock(written.at)] |> Enum.filter(& &1) |> Enum.join(", ")
  end

  @doc "The id of a note's pieces table, which the page reads again when a piece moves."
  @spec pieces_table(map()) :: String.t()
  def pieces_table(%{id: id}), do: "knowledge-note-pieces-" <> id

  defp stored(%AsyncResult{ok?: true, result: pieces}) when is_list(pieces), do: pieces
  defp stored(_pieces), do: []

  # The line under the pieces: the site's live model, or that none is set.
  defp model_line(%{embedder: key, model: model}) do
    gettext(
      "Model for embeddings: {$model} through {$embedder}, set in Settings. Changing it embeds every note again, in the background.",
      model: model,
      embedder: embedder_label(key)
    )
  end

  defp model_line(_none),
    do:
      gettext(
        "Model for embeddings: none is set in Settings yet, so search finds the pieces by their words."
      )

  defp embedder_label(key) do
    case Embedder.fetch(key) do
      {:ok, module} -> module.info().label
      :error -> key
    end
  end

  # A lesson's source is the run whose draft was judged. A run is read with the note as its reader
  # (`MishkaAutomation.Knowledge.NotePage.note/2`), so one they may not open is no link.
  defp source_path(%{added_through: :person, added_in_run: %{id: run_id}}),
    do: Routes.run_path(run_id)

  defp source_path(_note), do: nil

  # A note that a run kept, by a step or by its agent, opens the run; anyone else's the person.
  defp added_by_path(%{added_through: :person, added_by_id: id} = note, viewer)
       when is_binary(id),
       do: PersonLink.path(id, note.added_by_text, viewer)

  defp added_by_path(%{added_in_run: %{id: run_id}}, _viewer), do: Routes.run_path(run_id)
  defp added_by_path(%{added_in_run_id: run_id}, _viewer) when is_binary(run_id), do: nil

  defp added_by_path(%{added_by_id: id} = note, viewer),
    do: PersonLink.path(id, note.added_by_text, viewer)

  defp added_by_path(_note, _viewer), do: nil

  defp pieces_empty(%{state: :archived}), do: gettext("An archived note keeps no pieces.")

  defp pieces_empty(%{state: :old}),
    do: gettext("A note marked old leaves search, so its pieces are taken out until it is fresh.")

  defp pieces_empty(_note),
    do: gettext("They show here once the note is cut, a moment after it is saved.")

  ## Versions

  @doc "The Versions tab: every version, newest first, and the notes it replaced or that replaced it."
  def versions(assigns) do
    block = assigns.context.blocks[:versions]
    read = ok(block)

    assigns =
      assign(assigns,
        note: assigns.record,
        block: block,
        versions: (read && read.versions) || [],
        replaced_by: (read && read.replaced_by) || [],
        drawer: assigns.context[:drawer]
      )

    ~H"""
    <section
      class={[Sections.card_class(), "overflow-hidden"]}
      data-testid="knowledge-note-versions"
    >
      <.card_head
        title={gettext("Nothing is overwritten")}
        sub={
          gettext(
            "An edit adds a version and marks the older one old, so a past run can still show what it read."
          )
        }
      >
        <:actions>
          <button
            :if={@note.state != :archived and @context[:may_write?]}
            type="button"
            class="mk-btn inline-flex h-8 cursor-pointer items-center justify-center gap-1.5 rounded-[10px] border-0 bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[13px] text-[12.5px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)]"
            phx-click="head_edit"
            data-testid="knowledge-note-edit-version"
          >
            {gettext("Edit the note")}
          </button>
        </:actions>
      </.card_head>
      <div class={[th(), "grid-cols-[120px_minmax(0,1.4fr)_150px_110px_130px]"]}>
        <span>{gettext("Version")}</span>
        <span>{gettext("What")}</span>
        <span>{gettext("By")}</span>
        <span>{gettext("When")}</span>
        <span>{gettext("State")}</span>
      </div>
      <.skeleton :if={loading?(@block)} />
      <.link
        :for={newer <- @replaced_by}
        navigate={Routes.knowledge_note_path(newer.id)}
        class={[tr(), "grid-cols-[120px_minmax(0,1.4fr)_150px_110px_130px] text-inherit no-underline"]}
        data-testid="knowledge-note-replaced-by"
      >
        <span class="font-bold text-[#17161a]">{gettext("A newer note")}</span>
        <span class="truncate font-medium text-[#3a382f]">{newer.title}</span>
        <span class="text-[#5c5a54]">–</span>
        <span class="text-[#5c5a54]">{day(newer.inserted_at)}</span>
        <span><span class={pill(:ok)}>{gettext("Replaces this one")}</span></span>
      </.link>
      <button
        :for={version <- @versions}
        type="button"
        class={[
          tr(),
          "w-full cursor-pointer border-x-0 border-t-0 bg-transparent text-left grid-cols-[120px_minmax(0,1.4fr)_150px_110px_130px]"
        ]}
        phx-click={JS.push("knowledge_version", value: %{number: version.number})}
        data-testid="knowledge-note-version"
        data-number={version.number}
      >
        <span class="font-bold text-[#17161a]">{gettext("v{$n}", n: version.number)}</span>
        <span class="truncate font-medium text-[#3a382f]">
          {version.what_changed || first_version(version)}
          <span
            :if={version.__metadata__[:text_unchanged]}
            class="ml-1.5 text-[11.5px] font-medium text-[#8a877f]"
            data-testid="knowledge-note-version-text-unchanged"
          >
            · {gettext("Text unchanged")}
          </span>
        </span>
        <span class="truncate text-[#5c5a54]">{by_text(version)}</span>
        <span class="text-[#5c5a54]">{day(version.inserted_at)}</span>
        <span>
          <span class={pill((live_version?(@note, version) && :ok) || :mute)}>
            {(live_version?(@note, version) && gettext("The one search returns")) ||
              gettext("Marked old")}
          </span>
        </span>
      </button>
      <.link
        :if={@note.replaces}
        navigate={Routes.knowledge_note_path(@note.replaces_id)}
        class={[tr(), "grid-cols-[120px_minmax(0,1.4fr)_150px_110px_130px] text-inherit no-underline"]}
        data-testid="knowledge-note-replaces"
      >
        <span class="font-bold text-[#17161a]">{gettext("An older note")}</span>
        <span class="truncate font-medium text-[#3a382f]">{@note.replaces.title}</span>
        <span class="text-[#5c5a54]">–</span>
        <span class="text-[#5c5a54]">–</span>
        <span><span class={pill(:mute)}>{gettext("Replaced by this one")}</span></span>
      </.link>
      <div class={["border-t border-[#f0efea] px-5 py-[11px] text-[11.5px]", sub()]}>
        {gettext("Old versions are kept as long as a run record points to them.")}
      </div>
    </section>
    """
  end

  defp live_version?(note, version),
    do: version.number == note.version_number and note.state == :fresh

  defp by_text(%{calculations: %{by_text: text}}) when is_binary(text), do: text
  defp by_text(_version), do: gettext("a workflow")

  defp first_version(%{number: 1}), do: gettext("Kept")
  defp first_version(_version), do: gettext("Edited")

  @doc "The drawer of one version: what it says, the change, and whether search returns it."
  attr(:note, :map, required: true)
  attr(:version, :map, required: true)

  def version_drawer(assigns) do
    assigns = assign(assigns, :live?, live_version?(assigns.note, assigns.version))

    ~H"""
    <div class="flex flex-col gap-4" data-testid="knowledge-note-version-drawer">
      <section>
        <h3 class={h2()}>{gettext("What it says")}</h3>
        <p
          class="mt-2 whitespace-pre-wrap [overflow-wrap:anywhere] text-[13px] leading-[1.6] text-[#3a382f]"
          data-testid="knowledge-note-version-text"
          phx-no-format
        >{@version.summary || @version.text}</p>
      </section>
      <section>
        <h3 class={h2()}>{gettext("Change")}</h3>
        <.fact label={gettext("What")} value={@version.what_changed || first_version(@version)} />
        <.fact label={gettext("By")} value={by_text(@version)} />
        <.fact label={gettext("When")} value={day(@version.inserted_at)} />
      </section>
      <p class={["rounded-xl bg-[#faf9f6] px-3 py-2.5", sub()]}>
        {(@live? && gettext("This is the version a search returns.")) ||
          gettext("An old version. Only runs that read it then still show it.")}
      </p>
    </div>
    """
  end

  ## Used by runs

  @doc "The Used by runs tab: the latest reads, each opening its run."
  def runs(assigns) do
    block = assigns.context.blocks[:reads]
    read = ok(block)

    assigns =
      assign(assigns,
        note: assigns.record,
        block: block,
        reads: (assigns.record.state != :archived && read && read.reads) || [],
        month: (read && read.month) || 0
      )

    ~H"""
    <section class={[Sections.card_class(), "overflow-hidden"]} data-testid="knowledge-note-runs">
      <.card_head
        title={gettext("Read by")}
        sub={
          gettext(
            "A run keeps what it read, so a past run can still show it. \"Not allowed\" means the search never returned it to that caller."
          )
        }
      />
      <div class={[th(), "grid-cols-[minmax(0,1.3fr)_minmax(0,1.2fr)_130px_130px]"]}>
        <span>{gettext("Run or bot")}</span>
        <span>{gettext("Step")}</span>
        <span>{gettext("When")}</span>
        <span>{gettext("It was")}</span>
      </div>
      <.skeleton :if={loading?(@block)} />
      <.run_line
        :for={read <- @reads}
        read={read}
        class={[
          tr(),
          "grid-cols-[minmax(0,1.3fr)_minmax(0,1.2fr)_130px_130px] text-inherit no-underline"
        ]}
      >
        <span class="min-w-0">
          <span class="block truncate font-bold text-[#17161a]">{workflow_name(read)}</span>
          <span class={["block truncate text-[11.5px]", sub()]}>
            {run_number(read)}
          </span>
        </span>
        <span class="truncate text-[#3a382f]">{read.step_id || "–"}</span>
        <span class="text-[#5c5a54]">{day(read.inserted_at)}</span>
        <span>
          <span class={pill((read.outcome == :read && :ok) || :no)}>
            {(read.outcome == :read && gettext("Read")) || gettext("Not allowed")}
          </span>
        </span>
      </.run_line>
      <.empty
        :if={ok(@block) && @reads == []}
        title={runs_empty_title(@note)}
        text={runs_empty_text(@note)}
        testid="knowledge-note-reads-empty"
      />
      <div
        :if={@reads != []}
        class={["border-t border-[#f0efea] px-5 py-[11px] text-[11.5px]", sub()]}
      >
        {gettext("Showing the latest {$shown} of {$total} this month.",
          shown: length(@reads),
          total: @month
        )}
      </div>
    </section>
    """
  end

  attr(:read, :map, required: true)
  attr(:class, :any, required: true)
  slot(:inner_block, required: true)

  # A line of "Read by": it opens its run for who may open that run, else it only says so.
  defp run_line(%{read: %{run: %{id: _id}}} = assigns) do
    ~H"""
    <.link
      navigate={Routes.run_path(@read.run_id, step: @read.step_id)}
      class={@class}
      data-testid="knowledge-note-read"
      data-outcome={@read.outcome}
    >
      {render_slot(@inner_block)}
    </.link>
    """
  end

  defp run_line(assigns) do
    ~H"""
    <div class={@class} data-testid="knowledge-note-read" data-outcome={@read.outcome}>
      {render_slot(@inner_block)}
    </div>
    """
  end

  defp workflow_name(%{run: %{workflow: %{name: name}}}) when is_binary(name), do: name
  defp workflow_name(_read), do: gettext("A run")

  defp run_number(%{run: %{number: number} = run}) when is_integer(number),
    do: gettext("run {$number}", number: RunWords.number(run))

  defp run_number(_read), do: nil

  defp runs_empty_title(%{state: :archived}), do: gettext("Archived")
  defp runs_empty_title(_note), do: gettext("No run read it yet")

  defp runs_empty_text(%{state: :archived}), do: gettext("An archived note is read by nothing.")

  defp runs_empty_text(%{state: :needs_approval}),
    do: gettext("It waits for a person. Until then no search finds it, so no run reads it.")

  defp runs_empty_text(_note), do: gettext("It shows here the first time a step finds it.")

  ## Sharing

  @doc """
  The Sharing tab: who can find the note, with Ask to share it wider when the head offers it
  (`may_ask?` of the context: a writer, while it asks nothing and has a wider place), and every
  change of who can read it, its share requests among them; an open one
  pulses with Take it back for whoever asked and for a person who may share notes.
  """
  def sharing(assigns) do
    block = assigns.context.blocks[:sharing]
    note = assigns.record
    read = ok(block)
    actor = assigns.context.actor

    assigns =
      assign(assigns,
        note: note,
        block: block,
        rows: who_rows(note, (read && read.who) || []),
        history:
          history(
            %{note | history: (read && read.history) || note.history},
            (read && read.requests) || [],
            actor,
            assigns.context[:decides?]
          ),
        ask?: assigns.context[:may_ask?] == true
      )

    ~H"""
    <div class="grid grid-cols-12 items-start gap-4" data-testid="knowledge-note-sharing">
      <section class={[Sections.card_class(), "col-span-7 overflow-hidden max-[900px]:col-span-12"]}>
        <.card_head
          title={gettext("Who can find it")}
          sub={
            gettext(
              "A note is never found outside its memory and its site. Search is filtered before it ranks anything."
            )
          }
        />
        <div class={[th(), "grid-cols-[minmax(0,1fr)_120px]"]}>
          <span>{gettext("Who")}</span>
          <span>{gettext("Finds it")}</span>
        </div>
        <.skeleton :if={loading?(@block)} />
        <div
          :for={row <- @rows}
          class={[tr(), "grid-cols-[minmax(0,1fr)_120px]"]}
          data-testid="knowledge-note-who"
          data-key={row.key}
          data-answer={row.answer}
        >
          <span class="font-bold text-[#17161a]">{row.who}</span>
          <span><span class={pill(row.tone)}>{row.text}</span></span>
        </div>
        <div :if={@ask?} class="flex justify-end border-t border-[#f0efea] px-5 py-3">
          <Components.action_button
            variant={:primary}
            icon="users"
            phx-click="head_share"
            data-testid="knowledge-note-share-ask"
          >
            {gettext("Ask to share it wider")}
          </Components.action_button>
        </div>
      </section>
      <section class={[Sections.card_class(), "col-span-5 overflow-hidden max-[900px]:col-span-12"]}>
        <.card_head title={gettext("Its history")} sub={gettext("Every change of who can read it.")} />
        <div class="flex flex-col gap-2 px-5 pb-4">
          <div
            :for={line <- @history}
            class="flex flex-wrap items-start gap-2.5 rounded-xl bg-[#faf9f6] px-3 py-2.5"
            data-testid="knowledge-note-history"
            data-kind={line[:kind]}
          >
            <span class={[
              "mt-[5px] size-2 flex-none rounded-full",
              line.dot,
              line[:pulse] && "mk-pulse-a"
            ]}></span>
            <span class="min-w-0 flex-[1_1_200px]">
              <span class="block text-[12.5px] font-bold text-[#17161a]">{line.title}</span>
              <span :if={line.note} class={["block text-[11.5px]", sub()]}>{line.note}</span>
            </span>
            <span
              class={[
                "mt-0.5 whitespace-nowrap text-[10.5px] text-[#6f6d68]",
                Components.mono_font()
              ]}
              title={When.title(line.at, @note.site_id)}
            >
              {line.when}
            </span>
            <button
              :if={line[:take_back]}
              type="button"
              class={[b2(), "h-[28px]"]}
              phx-click="knowledge_share_take_back"
              phx-value-id={line.take_back}
              data-testid="knowledge-note-take-back"
            >
              {gettext("Take it back")}
            </button>
            <button
              :if={line[:undo]}
              type="button"
              class={[b2(), "h-[28px]"]}
              phx-click="knowledge_share_undo"
              phx-value-id={line.undo}
              data-testid="knowledge-note-share-undo"
            >
              {gettext("Undo")}
            </button>
          </div>
        </div>
      </section>
    </div>
    """
  end

  @doc """
  The rows of "Who can find it" for `note` from `answers`
  (`MishkaAutomation.Knowledge.NotePage.who/2`), in the board's words.
  """
  @spec who_rows(map(), keyword()) :: [map()]
  def who_rows(note, answers) do
    Enum.map(answers, fn {key, answer} ->
      %{
        key: key,
        answer: answer,
        who: who_text(key, note),
        text: answer_text(answer),
        tone: (answer == :yes && :ok) || :no
      }
    end)
  end

  defp who_text(:own, %{scope: :personal} = note),
    do:
      gettext("{$person}, in their own searches",
        person: note.added_by_text || gettext("Its owner")
      )

  defp who_text(:own, note),
    do: gettext("Its own {$scope}", scope: note.scope |> Words.scope_name() |> String.downcase())

  defp who_text(:project, _note), do: gettext("Workflows of its project")
  defp who_text(:other_project, _note), do: gettext("Bots of other projects")
  defp who_text(:outsider, _note), do: gettext("A person without this project")
  defp who_text(:other_site, _note), do: gettext("Another site")

  defp answer_text(:yes), do: gettext("Yes")
  defp answer_text(:no), do: gettext("No")
  defp answer_text(:never), do: gettext("Never")

  @doc """
  The lines of "Its history": the note kept, then each step of its life (`history`) and each of
  its share `requests`, with every answer undone or asked again since, oldest first, in the
  board's words. An open request offers Take it back to whoever asked (`actor`) and to a person
  who may share notes (`decides?`); an answer offers Undo to the person who gave it for ten
  minutes, as its message did.
  """
  @spec history(map(), [map()], map() | nil, boolean() | nil) :: [map()]
  def history(note, requests \\ [], actor \\ nil, decides? \\ false) do
    kept = %{
      kind: "kept",
      title: gettext("Kept: {$source}", source: Words.source(note)),
      note: gettext("Saved by {$person}", person: Words.kept_by(note)),
      at: note.inserted_at,
      dot: "bg-[#1f9d6b]"
    }

    asks = Enum.flat_map(requests, &asks(&1, actor, decides?))
    lines = Enum.map(note.history || [], &history_line/1)

    for line <- [kept | Enum.sort_by(lines ++ asks, &(&1.at || note.inserted_at), DateTime)],
        do: Map.put_new(line, :when, When.text(line.at, note.site_id))
  end

  # The lines of one request. Who asked and why stand on each that names what was asked, for who may
  # read the request itself: whoever asked, and a person who may share notes.
  defp asks(request, actor, decides?) do
    said = if decides? == true or asker?(request, actor), do: asked(request)

    for line <- [share_line(request, actor, decides?) | past_lines(request)],
        do: if(line[:ask?], do: %{line | note: sentences([said, line.note])}, else: line)
  end

  defp asker?(%{asked_by_id: id}, %{id: id}), do: true
  defp asker?(_request, _actor), do: false

  # A request nobody made by hand (a held note's, a lesson's) says only why.
  defp asked(%{origin: origin} = request) when origin in [:asked, :moved],
    do: answered(gettext("Asked by {$person}", person: by(request.asked_by_text)), request.why)

  defp asked(%{why: "" <> _some = why}), do: why
  defp asked(_nobody_said), do: nil

  defp sentences(said) do
    said
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.map_join(" ", &if(ended?(&1), do: &1, else: &1 <> "."))
  end

  # A quote that ends its own sentence, inside its quotation and isolate marks, ends this one too.
  defp ended?(text),
    do:
      text
      |> String.trim_trailing("\"")
      |> String.trim_trailing("\u2069")
      |> String.ends_with?([".", "!", "?"])

  defp share_line(%{state: :open} = request, actor, decides?) do
    %{
      kind: "share_open",
      title:
        gettext("Asks to be {$shared} since {$time}",
          shared: Words.share_asked(request),
          time: When.text(request.inserted_at, request.site_id)
        ),
      note: Words.share_readers(request) || gettext("Nobody else reads it until you ask."),
      when: gettext("open"),
      at: request.inserted_at,
      dot: "bg-[#d9a21b]",
      pulse: true,
      ask?: true,
      take_back: (decides? == true or asker?(request, actor)) && request.id
    }
  end

  defp share_line(%{state: :approved} = request, actor, _decides?) do
    request.decided_scope
    |> approved(request.decided_by_text, request.answer_reason, request.decided_at)
    |> Map.put(:undo, undo(request, actor))
  end

  defp share_line(%{state: :kept_narrow} = request, actor, _decides?) do
    request
    |> narrow(request.decided_by_text, request.answer_reason, request.decided_at)
    |> Map.put(:undo, undo(request, actor))
  end

  defp share_line(request, _actor, _decides?) do
    %{
      kind: "share_taken_back",
      title: gettext("Asked to be {$shared}", shared: Words.share_asked(request)),
      note: taken_back(Enum.find(request.past, &(&1["what"] == "taken_back"))),
      ask?: true,
      at: request.updated_at,
      dot: "bg-[#cfcdc6]"
    }
  end

  defp taken_back(%{"by_id" => _id} = line),
    do: gettext("Taken back by {$person}", person: by(line["by"]))

  defp taken_back(_line), do: gettext("The request was taken back")

  defp approved(scope, person, why, at) do
    %{
      kind: "share_approved",
      title: approved_title(scope),
      note: answered(gettext("Approved by {$person}", person: by(person)), why),
      ask?: true,
      at: at,
      dot: "bg-[#1f9d6b]"
    }
  end

  defp approved_title(:personal), do: gettext("Kept for its owner alone")

  defp approved_title(scope),
    do: gettext("Shared with {$place}", place: Share.shared_with(scope))

  defp narrow(request, person, why, at) do
    %{
      kind: "share_narrow",
      title: gettext("Asked to be {$shared}", shared: Words.share_asked(request)),
      note: answered(gettext("Kept narrow by {$person}", person: by(person)), why),
      ask?: true,
      at: at,
      dot: "bg-[#cfcdc6]"
    }
  end

  # The answers of `request` that no longer stand, and what ended each
  # (`MishkaAutomation.Resources.Changes.KnowledgeShareLog`); its own line says who took it back.
  defp past_lines(request) do
    for %{"what" => what} = line <- request.past, what != "taken_back" do
      past_line(what, line, request, at(line["at"]))
    end
  end

  defp past_line("approved", line, _request, at),
    do: approved(String.to_existing_atom(line["scope"]), line["by"], line["why"], at)

  defp past_line("kept_narrow", line, request, at),
    do: narrow(request, line["by"], line["why"], at)

  defp past_line("undone", line, _request, at) do
    past(
      "share_undone",
      gettext("The answer was undone"),
      gettext("Undone by {$person}. It asks again.", person: by(line["by"])),
      at
    )
  end

  defp past_line("again", _line, _request, at) do
    past(
      "share_again",
      gettext("Its look-again date came"),
      gettext("It asks again whether others still read it."),
      at
    )
  end

  defp past(kind, title, note, at),
    do: %{kind: kind, title: title, note: note, at: at, dot: "bg-[#cfcdc6]"}

  # Undo of an answer, for the person who gave it while it may still be taken back
  # (`MishkaAutomation.Resources.Changes.KnowledgeShareUndo.undoable?/2`): the request's id.
  defp undo(request, actor) do
    if MishkaAutomation.Resources.Changes.KnowledgeShareUndo.undoable?(request, actor),
      do: request.id
  end

  defp by(name) when is_binary(name) and name != "", do: name
  defp by(_nobody), do: gettext("a person")

  defp answered(nil, why), do: why
  defp answered(line, why) when is_binary(why) and why != "", do: line <> ": \"" <> why <> "\""
  defp answered(line, _why), do: line

  defp history_line(line) do
    at = at(line["at"])

    %{
      kind: line["what"],
      title: history_title(line),
      note: line |> history_by() |> answered(line["why"]),
      at: at,
      dot: "bg-[#cfcdc6]"
    }
  end

  defp history_title(%{"what" => "old"}), do: gettext("Marked old")
  defp history_title(%{"what" => "fresh"}), do: gettext("Marked fresh again")
  defp history_title(%{"what" => "archived"}), do: gettext("Archived")
  defp history_title(%{"what" => "back"}), do: gettext("Brought back")
  defp history_title(%{"what" => "mine"}), do: gettext("Kept for its owner alone")

  defp history_title(%{"what" => what, "from_name" => "" <> from, "to_name" => "" <> to})
       when what in ["moved", "placed"],
       do: gettext("Moved from {$from} to {$to}", from: from, to: to)

  defp history_title(%{"what" => what, "to_name" => "" <> to}) when what in ["moved", "placed"],
    do: gettext("Moved to {$memory}", memory: to)

  defp history_title(%{"what" => what}) when what in ["moved", "placed"],
    do: gettext("Moved to another memory")

  defp history_title(_line), do: gettext("Changed")

  defp history_by(%{"what" => "mine", "by" => "" <> name}),
    do: gettext("“Only me” by {$person}", person: name)

  defp history_by(%{"by" => "" <> name}), do: gettext("By {$person}", person: name)
  defp history_by(_nobody_named), do: nil

  defp at(text) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> at
      _error -> nil
    end
  end

  defp at(_text), do: nil

  ## Parts

  attr(:title, :string, required: true)
  attr(:sub, :string, default: nil)
  slot(:actions)

  defp card_head(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-4 pb-3">
      <div class="min-w-0">
        <h2 class={h2()}>{@title}</h2>
        <div :if={@sub} class={["mt-[3px]", sub()]}>{@sub}</div>
      </div>
      <div :if={@actions != []} class="flex flex-wrap items-center gap-2">
        {render_slot(@actions)}
      </div>
    </div>
    """
  end

  attr(:label, :string, required: true)
  attr(:value, :string, default: nil)
  attr(:navigate, :string, default: nil)

  defp fact(assigns) do
    ~H"""
    <div class="flex items-baseline justify-between gap-3.5 border-t border-[#f0efea] py-[9px]">
      <span class={["flex-none", sub()]}>{@label}</span>
      <.link
        :if={@navigate}
        navigate={@navigate}
        class="min-w-0 text-right text-[12.5px] font-extrabold text-[#4f4bcc] no-underline [overflow-wrap:anywhere]"
      >
        {@value}
      </.link>
      <span
        :if={!@navigate}
        class="min-w-0 text-right text-[12.5px] font-bold text-[#17161a] [overflow-wrap:anywhere]"
      >
        {@value || "–"}
      </span>
    </div>
    """
  end

  attr(:title, :string, required: true)
  attr(:text, :string, required: true)
  attr(:testid, :string, required: true)

  defp empty(assigns) do
    ~H"""
    <div class="flex flex-col items-center gap-2 px-5 py-[30px] text-center" data-testid={@testid}>
      <span class="flex size-10 items-center justify-center rounded-xl bg-[#f2f1ec] text-[#5c5a54]">
        <Components.glyph name="inbox" size={18} />
      </span>
      <div class="text-sm font-bold text-[#17161a]">{@title}</div>
      <div class={["max-w-[440px]", sub()]}>{@text}</div>
    </div>
    """
  end

  defp skeleton(assigns) do
    ~H"""
    <div class="flex flex-col gap-[11px] px-5 py-4">
      <span
        :for={width <- ~w(w-3/4 w-2/3 w-4/5 w-1/2)}
        class={["mk-skel mk-late block h-4 rounded", width]}
      ></span>
    </div>
    """
  end

  defp memory_line(%{name: name, kind: kind}),
    do: "#{name} (#{kind |> NoteForm.kind_text() |> String.downcase()})"

  defp memory_line(_memory), do: nil

  defp tags([]), do: nil
  defp tags(tags) when is_list(tags), do: Enum.join(tags, ", ")
  defp tags(_tags), do: nil

  defp first_words(text) when is_binary(text), do: String.slice(text, 0, 140)
  defp first_words(_text), do: ""

  # The day the page or the message of the note's current text bears, when it is there.
  defp dated(%{current_version: %{dated_on: %Date{} = day}}), do: day
  defp dated(_note), do: nil

  defp day(%DateTime{} = at), do: Localized.date(at, :yMMMd)
  defp day(_at), do: "–"

  defp pill(tone),
    do: ["rounded-full px-[9px] py-[3px] text-[11px] font-bold", Map.fetch!(@pills, tone)]

  defp ok(%AsyncResult{ok?: true, result: result}), do: result
  defp ok(_async), do: nil

  defp loading?(%AsyncResult{loading: loading}), do: loading != nil
  defp loading?(_block), do: true

  defp th, do: @th
  defp tr, do: @tr
  defp h2, do: [@h2, Components.space_font()]
  defp sub, do: @sub
  defp b2, do: @b2
end
