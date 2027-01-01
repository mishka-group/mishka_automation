# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Decisions.Parts do
  @moduledoc """
  The parts of the Decisions page (#30) and Automation's own entries in its slots
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`, page `automation.decisions`):

    * `:tab`: the deck's tabs, Waiting, Answered and Expired, counted from the deck's counts; a
      plugin's tab is drawn in the deck in their place;
    * `:panel`: a block under "Who may answer" on the chosen card: "Ask the assistant to fix it" on the
      card of a changed answer (`MishkaAutomationWeb.Decisions.AnswerFixPanel`);
    * `:card_action`: a button beside the answer buttons (none of Automation's own).

  Registered in `MishkaAutomation.Application`. The function components draw the design's deck
  card, the chosen card's blocks and the rows of "Answered lately".
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.CardClass
  alias MishkaAutomation.Decisions.{Card, Settings}
  alias MishkaAutomation.StepType.Recover
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Decisions.{AnswerFixPanel, Asker, Draft, Press, ToolKey}
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Run.Page, as: RunPage
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCoreWeb.Live.Admin.LivePage
  alias Phoenix.LiveView.JS

  @page MishkaAutomation.Events.decisions_page()
  @coding MishkaAutomation.Coding.plugin()
  @areas [
    "admin:dashboard:automation:decision",
    "admin:dashboard:automation:workflow"
  ]

  @impl true
  def call(%{page: @page, kind: :tab, parts: parts} = data) do
    tabs = [
      %{
        key: "waiting",
        label: gettext_noop("Waiting"),
        order: 10,
        permissions: @areas,
        render: {__MODULE__, :tab},
        count: {__MODULE__, :waiting}
      },
      %{
        key: "answered",
        label: gettext_noop("Answered"),
        order: 20,
        permissions: @areas,
        render: {__MODULE__, :tab},
        count: {__MODULE__, :answered}
      },
      %{
        key: "expired",
        label: gettext_noop("Expired"),
        order: 30,
        permissions: @areas,
        render: {__MODULE__, :tab},
        count: {__MODULE__, :expired}
      }
    ]

    {:reply, %{data | parts: parts ++ tabs}}
  end

  def call(%{page: @page, kind: :panel, parts: parts} = data) do
    panel = %{
      key: "answer_fix",
      label: gettext_noop("Ask the assistant to fix it"),
      order: 10,
      permissions: @areas,
      component: AnswerFixPanel
    }

    {:reply, %{data | parts: parts ++ [panel]}}
  end

  def call(data), do: {:reply, data}

  @doc "The page's own tab keys."
  @spec own_tabs() :: [String.t()]
  def own_tabs, do: ["waiting", "answered", "expired"]

  @doc false
  def waiting(%{waiting: n}), do: n
  def waiting(_counts), do: nil
  @doc false
  def answered(%{answered: n}), do: n
  def answered(_counts), do: nil
  @doc false
  def expired(%{expired: n}), do: n
  def expired(_counts), do: nil

  @doc "An own tab draws nothing of its own: the page draws the deck for it."
  def tab(assigns), do: ~H""

  @doc "The pill of a card's class: its word in its tone."
  @spec class_entry(String.t() | nil) :: map()
  def class_entry(key) do
    class = CardClass.fetch(key).info()
    tone = %{amber: :warn, indigo: :info, rose: :bad, grey: :mute}[class.tone] || :mute
    Map.merge(Design.tone(tone), %{label: class.label, pulse: nil})
  end

  @doc """
  The look of an answer, one set for the whole page: approved and answered green with a check,
  asked for changes indigo with a speech bubble (the note that goes back), rejected rose with a
  cross, anything else (a card nobody answered) grey with a clock. Each entry carries the `:tone`
  name, the `:icon`, the `:label` and the tone's classes, so a pill, a square or a box in the same
  state looks alike.
  """
  @spec answer_entry(atom() | nil) :: map()
  def answer_entry(:approved), do: entry(:ok, "check", gettext("Approved"))
  def answer_entry(:changes), do: entry(:info, "chat", gettext("Asked for changes"))
  def answer_entry(:rejected), do: entry(:bad, "x", gettext("Rejected"))
  def answer_entry(:answered), do: entry(:ok, "check", gettext("Answered"))
  def answer_entry(_none), do: expired_entry()

  @doc "The look of a card nobody answered in time."
  @spec expired_entry() :: map()
  def expired_entry, do: entry(:mute, "clock", gettext("Expired"))

  @doc "The look of a card the agent that asked took back."
  @spec taken_back_entry() :: map()
  def taken_back_entry, do: entry(:mute, "undo", gettext("Taken back"))

  @doc "The look of a card whose call can't happen any more: its outside server, or the right of its person, is gone."
  @spec gone_entry() :: map()
  def gone_entry, do: entry(:mute, "x", gettext("Can't happen any more"))

  defp withdrawn_entry, do: entry(:mute, "x", gettext("Not needed any more"))

  @doc """
  Whether `card` ended with no answer: nobody gave one in time, its agent took it back, or its
  call can't happen any more.
  """
  @spec unanswered?(map()) :: boolean()
  def unanswered?(%{state: state}), do: state in [:expired, :taken_back, :cancelled]

  @doc """
  Who left a card with no answer, in two words: "nobody answered", or its agent. A cancelled card says its
  own reason instead (`MishkaAutomation.Decisions.Card.gone_text/1`).
  """
  @spec unanswered_text(map()) :: String.t()
  def unanswered_text(%{state: :taken_back, decision: %{"window_closed" => true}}),
    do: gettext("its window was closed")

  def unanswered_text(%{state: :taken_back}), do: gettext("by the agent")
  def unanswered_text(_expired), do: gettext("nobody answered")

  @doc "The look of a card that still waits for a person."
  @spec waiting_entry() :: map()
  def waiting_entry, do: entry(:warn, "user", gettext("Waiting"))

  @doc "The look of a card in its state: waiting, expired, taken back, or the answer it got."
  @spec state_entry(map()) :: map()
  def state_entry(%{state: :open}), do: waiting_entry()
  def state_entry(%{state: :expired}), do: expired_entry()
  def state_entry(%{state: :taken_back}), do: taken_back_entry()

  def state_entry(%{state: :cancelled, decision: %{"withdrawn" => _why}}), do: withdrawn_entry()
  def state_entry(%{state: :cancelled}), do: gone_entry()

  def state_entry(%{answer_kind: kind} = card) do
    case Recover.answered(card) do
      nil -> answer_entry(kind)
      "stop" -> entry(:bad, "x", Recover.label("stop"))
      way -> entry(:ok, "check", Recover.label(way))
    end
  end

  @doc """
  The look of the pane with no card chosen: grey with an inbox on every tab and filter
  (`:empty`, the deck just answered to its last card, is green with a check: "That was the last
  card").
  """
  @spec none_entry(atom() | map() | nil) :: map()
  def none_entry(:empty), do: entry(:ok, "checkc", gettext("Nothing waiting"))
  def none_entry(_arrived), do: entry(:mute, "inbox", gettext("No card here"))

  defp entry(tone, icon, label),
    do: Map.merge(Design.tone(tone), %{tone: tone, icon: icon, label: label, pulse: nil})

  @doc """
  An icon in a square of its state's tone, the same shape on every card and answer: centred in
  its square at all three sizes. An entry with a `:soft` tint (`settled_tone/1`) uses it, so the
  square shows on a pane of the tone's own background. `lively` pops the icon in once, scaled up
  from where it stands (`mk-pop`), never sliding.
  """
  attr(:entry, :map, required: true)
  attr(:size, :atom, default: :md, values: [:sm, :md, :lg])
  attr(:lively, :boolean, default: false)
  attr(:testid, :string, default: "state-square")

  def state_square(assigns) do
    assigns = assign(assigns, :look, square_look(assigns.size))

    ~H"""
    <span
      class={[
        "grid flex-none place-items-center",
        @look.box,
        Map.get(@entry, :soft, @entry.bg),
        @entry.fg
      ]}
      data-testid={@testid}
      data-tone={@entry.tone}
    >
      <Components.glyph
        name={@entry.icon}
        size={@look.icon}
        stroke={@look.stroke}
        class={@lively && "mk-pop"}
      />
    </span>
    """
  end

  defp square_look(:sm), do: %{box: "size-6 rounded-lg", icon: 14, stroke: "2.2"}
  defp square_look(:md), do: %{box: "size-10 rounded-xl", icon: 18, stroke: "1.9"}
  defp square_look(:lg), do: %{box: "size-12 rounded-2xl", icon: 24, stroke: "2.2"}

  @doc "The from line of a card: its workflow, its step and its project."
  @spec from(map()) :: String.t()
  def from(%{decision: decision}) do
    d = decision || %{}

    step =
      case {d["step_number"], d["steps_total"]} do
        {n, total} when is_integer(n) and is_integer(total) ->
          gettext("step {$n} of {$total}", n: n, total: total)

        _none ->
          nil
      end

    [d["workflow_name"], step, d["project_name"]]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  @doc ~s(The words of a person: the name `MishkaAutomation.People.by_id/2` gave them, or "someone".)
  @spec person(map() | nil) :: String.t()
  def person(%{name: name}) when is_binary(name), do: name

  def person(%{email: email} = account) when not is_nil(email),
    do: MishkaAutomation.People.display(account)

  def person(_none), do: gettext("someone")

  @doc """
  What a given `card` says to the reader `me` (their id): the giver reads whom they gave it to and
  that they may still answer it, the person it was given to reads who gave it to them, and anyone
  else reads both names. A card that moved on by itself names no giver.
  """
  @spec given_words(map(), String.t() | nil) :: String.t()
  def given_words(%{given_by_id: me} = card, me) when is_binary(me) do
    names = [name: person(card.given_to), ago: WorkflowParts.ago(card.given_at)]

    case Settings.email?(card.site_id) do
      true ->
        gettext(
          "You gave this card to {$name} {$ago}. They were told in the admin and by email. You can still answer it until they do.",
          names
        )

      false ->
        gettext(
          "You gave this card to {$name} {$ago}. They were told in the admin. You can still answer it until they do.",
          names
        )
    end
  end

  def given_words(%{given_to_id: me, given_by_id: nil} = card, me),
    do: gettext("This card was given to you {$ago}.", ago: WorkflowParts.ago(card.given_at))

  def given_words(%{given_to_id: me} = card, me),
    do:
      gettext("{$name} gave you this card {$ago}.",
        name: person(card.given_by),
        ago: WorkflowParts.ago(card.given_at)
      )

  def given_words(%{given_by_id: nil} = card, _me),
    do:
      gettext("This card was given to {$name} {$ago}.",
        name: person(card.given_to),
        ago: WorkflowParts.ago(card.given_at)
      )

  def given_words(card, _me),
    do:
      gettext("{$giver} gave this card to {$name} {$ago}.",
        giver: person(card.given_by),
        name: person(card.given_to),
        ago: WorkflowParts.ago(card.given_at)
      )

  @doc """
  The person whose face stands beside `given_words/2`: the first one the line names, so the giver,
  but for the giver themselves whom they gave it to.
  """
  @spec given_face(map(), String.t() | nil) :: String.t()
  def given_face(%{given_by_id: nil} = card, _me), do: person(card.given_to)
  def given_face(%{given_by_id: me} = card, me), do: person(card.given_to)
  def given_face(card, _me), do: person(card.given_by)

  @doc "A duration in words, as the design says how long a run waited: 45 s, 6 min, 2 h, 72 h."
  @spec waited(integer() | nil) :: String.t()
  def waited(nil), do: "—"
  def waited(seconds) when seconds < 60, do: gettext("{$n} s", n: seconds)
  def waited(seconds) when seconds < 3600, do: gettext("{$n} min", n: div(seconds, 60))
  def waited(seconds), do: gettext("{$n} h", n: div(seconds, 3600))

  @doc "Seconds left under which a card's time left turns amber."
  @spec warn() :: pos_integer()
  def warn, do: 3600

  @doc "Whether the card's time left is under `warn/0` at `now`."
  @spec hot?(map(), DateTime.t()) :: boolean()
  def hot?(%{until: %DateTime{} = until}, now), do: DateTime.diff(until, now) < warn()
  def hot?(_card, _now), do: false

  @avatar_tones [
    "bg-[#eeedfb] text-[#4f4bcc]",
    "bg-[#e9f6ef] text-[#177a53]",
    "bg-[#fbf0e3] text-[#8a5a00]",
    "bg-[#eef1fb] text-[#3d55b8]",
    "bg-[#fbeef1] text-[#a23a52]",
    "bg-[#f2f1ec] text-[#5c5a54]"
  ]

  @doc """
  The colours of a person's avatar, picked from the name as the design picks them, so the same
  person has the same colours on every page.
  """
  @spec avatar_class(String.t()) :: String.t()
  def avatar_class(name) when is_binary(name) do
    n = name |> String.to_charlist() |> Enum.reduce(0, &rem(&2 * 31 + &1, 997))
    Enum.at(@avatar_tones, rem(n, length(@avatar_tones)))
  end

  def avatar_class(_name), do: List.last(@avatar_tones)

  @doc """
  One card of the deck: its kind pill and the time left, its title and its from line ("Given to
  {name}" first when it was given). An answered card shows its answer in the pill, how long it
  waited and who answered; an expired one "Expired" and "nobody answered", one its agent took back
  "Taken back". The chosen one has the
  purple edge from 900px up (below it no card is open beside the list); one that just arrived is
  washed once. A master sees its site's name (`site`).

  Below 900px, where the list has the screen to itself, pressing a card follows `patch` (the
  page's address with the card in it, `phone_open/1`), so every card opens on its own view.

  A card just answered (`settled`) stays in the list for a moment in the answer's colour, with the
  answer's icon in its square and its word (green check for Approved, rose cross for Rejected, as
  the tags are). When
  `leaving` is set it fades and folds away in its place over `fold_ms/0`: a hidden mark inside the
  row runs `JS.hide` on the row as it appears (`phx-mounted`), so the cards under it follow
  smoothly and nothing jumps. The motion is off under `prefers-reduced-motion`.
  """
  attr(:card, :map, required: true)
  attr(:chosen, :boolean, default: false)
  attr(:fresh, :boolean, default: false)
  attr(:event, :string, default: "pick")
  attr(:patch, :string, default: nil)
  attr(:open_id, :string, default: nil, doc: "the id of the link `patch` draws")
  attr(:me, :string, default: nil)
  attr(:site, :string, default: nil, doc: "the card's site's name, shown to a master")
  attr(:settled, :atom, default: nil, doc: "the answer just given, while the card still shows")
  attr(:leaving, :boolean, default: false, doc: "the settled card fades and folds out now")

  def deck_card(assigns) do
    assigns = assign(assigns, :tone, settled_tone(assigns.settled))

    ~H"""
    <div
      id={"row-" <> @card.id}
      class={["relative rounded-[13px]", @settled && "overflow-hidden"]}
      data-settled={@settled && to_string(@settled)}
    >
      <span
        :if={@settled && @leaving}
        id={"fold-" <> @card.id}
        class="hidden"
        phx-mounted={fold("#row-" <> @card.id)}
      ></span>
      <button
        type="button"
        id={"card-#{@card.id}"}
        phx-click={@event}
        phx-value-id={@card.id}
        data-testid="deck-card"
        data-card={@card.id}
        aria-pressed={to_string(@chosen)}
        class={[
          "mk-card box-border block w-full cursor-pointer rounded-[13px] border px-3 py-[11px] text-left leading-[normal] text-[#1b1a18]",
          @chosen && !@settled &&
            "border-[#ecebe6] bg-white min-[900px]:border-[#8b87ea] min-[900px]:bg-[#faf9ff]",
          !@chosen && !@settled && "border-[#ecebe6] bg-white",
          @settled &&
            ["border-l-4 transition-colors duration-150", @tone.bg, @tone.border, @tone.edge],
          @fresh && "mk-new"
        ]}
      >
        <span :if={@settled} class="flex items-center gap-2" data-testid="card-settled">
          <.state_square entry={@tone} size={:sm} lively testid="card-settled-icon" />
          <span class={["text-[12.5px] font-extrabold", @tone.fg]}>{@tone.label}</span>
        </span>
        <span :if={!@settled} class="flex items-center justify-between gap-2">
          <span class="inline-flex min-w-0 flex-wrap items-center gap-1.5">
            <.urgent card={@card} testid="card-urgent" />
            <.tag entry={card_tag(@card)} testid="card-kind" />
          </span>
          <.time_left
            :if={@card.state == :open && @card.until}
            id={"card-left-" <> @card.id}
            until={@card.until}
            warn={warn()}
            class={[
              "text-[11px] font-semibold leading-[1.32] text-[#5c5a54] data-[warning]:text-[#8a5a00]",
              Components.mono_font()
            ]}
            data-testid="card-left"
          />
          <span
            :if={@card.state == :answered}
            class={["text-[11px] font-semibold leading-[1.32] text-[#5c5a54]", Components.mono_font()]}
            data-testid="card-left"
          >
            {gettext("waited {$time}", time: waited(@card.waited_seconds))}
          </span>
          <span
            :if={@card.state in [:expired, :taken_back]}
            class={["text-[11px] font-semibold leading-[1.32] text-[#5c5a54]", Components.mono_font()]}
            data-testid="card-left"
          >
            {unanswered_text(@card)}
          </span>
        </span>
        <span class="mt-[7px] block text-[13px] font-bold text-[#17161a]">{@card.title}</span>
        <Asker.line card={@card} class="text-[11.5px]" />
        <span
          :if={@card.state == :cancelled}
          class="mt-0.5 block text-[11.5px] font-semibold text-[#3a382f] [overflow-wrap:anywhere]"
          data-testid="card-gone"
        >
          {Card.gone_text(@card)}
        </span>
        <ToolKey.line decision={@card.decision} />
        <span class="mt-0.5 block text-[11.5px] font-medium text-[#6f6d68]" data-testid="card-from">
          {deck_from(@card, @me)}
        </span>
        <span
          :if={@site}
          class="mt-1 block truncate text-[11px] font-semibold text-[#4f4bcc]"
          data-testid="card-site"
        >
          {@site}
        </span>
      </button>
      <.phone_open :if={@patch} id={@open_id} patch={@patch} label={@card.title} />
    </div>
    """
  end

  @doc """
  A link over the whole of its row or card, shown only below 900px, where a decision opens on its
  own view (the page's address with `?card=`) and not in the drawer or the side panel it opens in
  from 900px up. Its parent is positioned (`relative`). Back from the card, the page focuses the
  link by its `id`, which brings the card back into view in the list.
  """
  attr(:id, :string, default: nil)
  attr(:patch, :string, required: true)
  attr(:label, :string, required: true)

  def phone_open(assigns) do
    ~H"""
    <.link
      id={@id}
      patch={@patch}
      class="absolute inset-0 z-[2] hidden rounded-[inherit] outline-none focus-visible:outline-2 focus-visible:outline-[#5b57d6] max-[900px]:block"
      data-testid="phone-open"
    >
      <span class="sr-only">{@label}</span>
    </.link>
    """
  end

  @fold_ms 220

  @doc "How long, in milliseconds, an answered card takes to fade and fold out of the list."
  @spec fold_ms() :: pos_integer()
  def fold_ms, do: @fold_ms

  # The fade and fold of an answered card leaving the list, run by the browser on the row `to`:
  # its height and its opacity go to nothing together, and the row is hidden at the end.
  defp fold(to) do
    JS.hide(
      to: to,
      transition: {
        "transition-all duration-200 ease-in motion-reduce:transition-none",
        "max-h-40 opacity-100",
        "max-h-0 opacity-0 -mb-2"
      },
      time: @fold_ms
    )
  end

  @edges %{
    ok: {"border-l-[#1f9d6b]", "bg-[#d6eee1]"},
    bad: {"border-l-[#c8546d]", "bg-[#f7dce2]"},
    info: {"border-l-[#6d69e6]", "bg-[#e4e2f7]"},
    mute: {"border-l-[#a8a5a0]", "bg-[#e4e2dc]"}
  }

  @doc """
  The colours of an answer shown on its own, from the same entry as its pill: green for an approval
  or an answer, rose for a rejection, indigo for a request for changes. `edge` is the left bar of
  a card and `soft` the stronger tint of the square on a pane of the tone's own background.
  """
  @spec settled_tone(atom() | nil) :: map()
  def settled_tone(kind) do
    entry = answer_entry(kind)
    {edge, soft} = Map.fetch!(@edges, entry.tone)
    Map.merge(entry, %{edge: edge, soft: soft})
  end

  defp card_tag(%{state: :open} = card), do: class_entry(card.card_class)
  defp card_tag(card), do: state_entry(card)

  defp deck_from(%{state: :open, given_to_id: me} = card, me) when is_binary(me),
    do: gettext("Given to you") <> " · " <> from(card)

  defp deck_from(%{state: :open, given_to_id: given} = card, _me) when not is_nil(given),
    do: gettext("Given to {$name}", name: person(card.given_to)) <> " · " <> from(card)

  defp deck_from(%{state: :answered} = card, me) do
    who = if card.answered_by_id == me, do: gettext("you"), else: person(card.answered_by)
    workflow_name(card) <> " · " <> gettext("by {$name}", name: who)
  end

  defp deck_from(%{state: state} = card, _me) when state in [:expired, :taken_back, :cancelled],
    do: workflow_name(card)

  defp deck_from(card, _me), do: from(card)

  @doc "The name of the card's workflow, as the card keeps it."
  @spec workflow_name(map()) :: String.t()
  def workflow_name(%{decision: %{"workflow_name" => name}}) when is_binary(name), do: name
  def workflow_name(_card), do: ""

  @most_rows 6
  @most_letters 160
  @most_lines 4

  @doc """
  On a card that asks again after "Ask for changes": what was asked to change, and who asked
  (`changes` of `MishkaAutomation.Decisions.Card`). Test id: `card-changes`.
  """
  attr(:card, :map, required: true)
  attr(:class, :any, default: nil)

  def asked_changes(%{card: %{decision: %{"changes" => %{"note" => note} = asked}}} = assigns) do
    assigns = assign(assigns, note: note, by: asked["by"] || gettext("someone"))

    ~H"""
    <div
      class={["border-s-2 border-[#dcdbf5] ps-3 [overflow-wrap:anywhere]", @class]}
      data-testid="card-changes"
    >
      <div class="text-[10.5px] font-bold text-[#6f6d68]">
        {gettext("{$name} asked for changes", name: @by)}
      </div>
      <p
        class="m-0 mt-1 whitespace-pre-line text-[12.5px] font-medium leading-[1.6] text-[#3a382f]"
        phx-no-format
      >{@note}</p>
    </div>
    """
  end

  def asked_changes(assigns), do: ~H""

  attr(:card, :map, required: true)
  attr(:class, :any, default: nil)

  slot(:all, required: true, doc: "the way to the whole, drawn when something is cut")

  @doc """
  What a card asks about, when its own words show none of it: the values the step before it handed on, by
  name, each cut after #{@most_lines} lines (`MishkaAutomation.Decisions.Card`, its `look` with `on_card`). Test ids:
  `card-handed-on`, each `card-handed-row`.
  """
  def handed_on(%{card: %{decision: %{"look" => %{"on_card" => true} = look}}} = assigns) do
    {aside, rows} = Enum.split_with(look["rows"] || [], & &1["aside"])

    assigns =
      assign(assigns,
        title: look["title"],
        rows: Enum.take(rows, @most_rows),
        cut?:
          aside != [] or length(rows) > @most_rows or is_binary(look["text"]) or
            Enum.any?(rows, &long?/1)
      )

    ~H"""
    <div
      class={["border-s-2 border-[#ecebe6] ps-3 [overflow-wrap:anywhere]", @class]}
      data-testid="card-handed-on"
    >
      <div class="text-[10.5px] font-bold text-[#6f6d68]">{@title}</div>
      <dl class="m-0 mt-1.5 flex flex-col gap-2">
        <div :for={row <- @rows} data-testid="card-handed-row">
          <dt class="text-[11.5px] font-bold text-[#17161a]">{row["name"]}</dt>
          <dd
            class="m-0 line-clamp-4 whitespace-pre-line text-[12.5px] font-medium leading-[1.6] text-[#3a382f]"
            phx-no-format
          >{shown(row["value"])}</dd>
        </div>
      </dl>
      <div :if={@cut?} class="mt-1.5">{render_slot(@all)}</div>
    </div>
    """
  end

  def handed_on(assigns), do: ~H""

  defp long?(%{"value" => value}) when is_binary(value),
    do:
      String.length(value) > @most_letters or
        length(String.split(value, "\n")) > @most_lines or Draft.html(value) != nil

  defp long?(_row), do: false

  # A page's text reads as its words here; the whole shows it as it is written.
  defp shown(value) when is_binary(value),
    do: if(Draft.html(value), do: Draft.opening(value), else: value)

  defp shown(value), do: value

  @doc """
  What a yes to an approval step's card lets through beside the run going on (`lets` of
  `MishkaAutomation.Decisions.Card`): each write by its tool, in the words its own card would say, and
  the whole of it behind a line that opens. Nothing for a card that lists none, or that was refused.
  Test ids: `card-lets`, each `card-let`, `card-let-lines`, `card-let-whole`.
  """
  attr(:card, :map, required: true)
  attr(:class, :any, default: nil)

  def lets_through(assigns) do
    assigns = assign(assigns, :writes, let_through(assigns.card))

    ~H"""
    <div :if={@writes != []} class={@class} data-testid="card-lets">
      <div class="text-[10.5px] font-bold text-[#6f6d68]">
        {gettext("This yes also lets through")}
      </div>
      <ul class="m-0 mt-2 flex list-none flex-col gap-2 p-0">
        <li
          :for={write <- @writes}
          class="rounded-xl border border-[#ecebe6] bg-white px-[13px] py-[11px] [overflow-wrap:anywhere]"
          data-testid="card-let"
        >
          <div class="text-[12.5px] font-bold text-[#17161a]">{write["name"]}</div>
          <p
            :if={write["veiled"]}
            class="m-0 mt-1 text-[12.5px] font-medium text-[#6f6d68]"
            data-testid="card-let-own"
          >
            {gettext("It asks on a card of its own.")}
          </p>
          <div
            :if={!write["veiled"]}
            class="mt-1 whitespace-pre-line text-[12.5px] font-medium leading-[1.6] text-[#3a382f]"
            data-testid="card-let-lines"
            phx-no-format
          >{write["lines"]}</div>
          <details :if={rows(write) != []} class="mt-1.5" data-testid="card-let-whole">
            <summary class="cursor-pointer text-[12px] font-bold text-[#4f4bcc]">
              {write["look"]["label"]}
            </summary>
            <dl class="m-0 mt-1.5 flex flex-col gap-2">
              <div :for={row <- rows(write)}>
                <dt class="text-[11.5px] font-bold text-[#17161a]">{row["name"]}</dt>
                <dd
                  class="m-0 whitespace-pre-line text-[12.5px] font-medium leading-[1.6] text-[#3a382f]"
                  phx-no-format
                >{row["value"]}</dd>
              </div>
            </dl>
          </details>
        </li>
      </ul>
      <p
        :if={@card.state == :open and Enum.any?(@writes, &(!&1["veiled"]))}
        class="m-0 mt-2 text-[11.5px] font-medium text-[#6f6d68]"
      >
        {gettext("It asks on a card of its own when any of this changes first.")}
      </p>
    </div>
    """
  end

  defp let_through(%{state: state, answer_kind: kind, decision: %{"lets" => [_ | _] = writes}})
       when state == :open or kind == :approved,
       do: writes

  defp let_through(_lists_none_or_refused), do: []

  defp rows(write), do: get_in(write, ["look", "rows"]) || []

  @doc """
  The lines the agent added under its request while the card waits
  (`MishkaAutomation.Decisions.Card.added_lines/1`), each with who wrote it and when: its own
  words, so they are set apart from what the call does. Nothing when it added none.
  """
  attr(:card, :map, required: true)
  attr(:class, :any, default: nil)

  def added_lines(assigns) do
    assigns = assign(assigns, :lines, Card.added_lines(assigns.card.decision))

    ~H"""
    <div :if={@lines != []} class={@class} data-testid="card-lines">
      <div class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Added by the agent")}</div>
      <ul class="m-0 mt-2 flex list-none flex-col gap-2 p-0">
        <li
          :for={line <- @lines}
          class="border-s-2 border-[#dcdbf5] ps-3 [overflow-wrap:anywhere]"
          data-testid="card-line"
        >
          <div class="text-[12.5px] font-medium leading-[1.6] text-[#3a382f]">{line.text}</div>
          <div class="text-[11px] font-medium text-[#6f6d68]">
            {line.by} · {WorkflowParts.ago(line.at)}
          </div>
        </li>
      </ul>
      <p class="m-0 mt-2 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext("Its own words. A yes still runs the request above as it was asked.")}
      </p>
    </div>
    """
  end

  @doc """
  What stands in the place of the words of a card the reader may only know of
  (`MishkaAutomation.Decisions.Card.veiled_text/1`). Nothing for a card they read whole.
  """
  attr(:card, :map, required: true)
  attr(:class, :any, default: nil)

  def veiled(assigns) do
    ~H"""
    <p
      :if={text = Card.veiled_text(@card)}
      class={["m-0 text-[12.5px] font-medium leading-[1.6] text-[#3a382f]", @class]}
      data-testid="card-veiled"
    >
      {text}
    </p>
    """
  end

  @doc "A pill with no dot, as the design draws a card's kind and an answer: words in a tone."
  attr(:entry, :map, required: true)
  attr(:testid, :string, default: nil)

  def tag(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold leading-[normal]",
        @entry.bg,
        @entry.fg
      ]}
      data-testid={@testid}
    >
      {@entry.label}
    </span>
    """
  end

  @doc "The mark of a card whose step is set to Urgent; nothing for any other."
  attr(:card, :map, required: true)
  attr(:testid, :string, required: true)

  def urgent(assigns) do
    ~H"""
    <.tag :if={@card.urgent} entry={entry(:bad, "bolt", gettext("Urgent"))} testid={@testid} />
    """
  end

  @doc "The skeleton of the deck while it reads: three cards."
  def deck_loading(assigns) do
    ~H"""
    <div class="flex flex-col gap-2" aria-busy="true" data-testid="deck-loading">
      <div :for={_ <- 1..3} class="mk-skel h-[86px] rounded-xl"></div>
    </div>
    """
  end

  @doc """
  The buttons of the card of a failed group: try it again, carry on, or stop the run
  (`MishkaAutomation.StepType.Recover.ways/0`). Each presses `"recover"` with the card, what was read of
  it and its `answer`.
  """
  attr(:card, :map, required: true)
  attr(:guarded, :boolean, default: false)
  attr(:testid, :string, required: true)
  attr(:class, :any, default: nil)

  def recover_ways(assigns) do
    ~H"""
    <Components.action_button
      :for={way <- Recover.ways()}
      variant={way_look(way)}
      class={@class}
      phx-click="recover"
      phx-value-id={@card.id}
      phx-value-version={Press.version(@card)}
      phx-value-answer={way}
      disabled={@guarded}
      data-testid={"#{@testid}-#{way}"}
    >
      {Recover.label(way)}
    </Components.action_button>
    """
  end

  defp way_look("again"), do: :primary
  defp way_look("stop"), do: :danger_outline
  defp way_look(_carry_on), do: :secondary

  @doc """
  The question "Stop the run" of such a card asks first, with a reason the person may leave out.
  """
  @spec stop_question() :: keyword()
  def stop_question,
    do: [
      title: gettext("Stop the run?"),
      body: gettext("The run ends as failed. This cannot be taken back."),
      tone: :danger,
      confirm_label: Recover.label("stop"),
      reason: [
        label: gettext("Why (kept with the run, may be left empty)"),
        placeholder: gettext("The shop it asks is closed today")
      ]
    ]

  @doc """
  What is asked before an answer with a date long past is sent: `past` holds the label and the date of
  each (`MishkaAutomation.Decisions.AnswerForm.long_past/2`).
  """
  @spec past_question([{String.t(), String.t()}]) :: keyword()
  def past_question(past) do
    dates = Enum.map_join(past, ", ", fn {label, date} -> "#{label}: #{date}" end)

    [
      title: gettext("This date is long past"),
      body: gettext("{$dates}. Is the year right?", dates: dates),
      tone: :info,
      confirm_label: gettext("Yes, answer with it")
    ]
  end

  @doc "The answer `way` of such a card as it is sent, with what the person wrote in `params`, if anything."
  @spec recover_answer(String.t(), map()) :: map()
  def recover_answer(way, params) do
    case params |> Map.get("reason", "") |> String.trim() |> String.slice(0, 500) do
      "" -> %{"answer" => way}
      note -> %{"answer" => way, "note" => note}
    end
  end

  @doc "The result box of an answered card."
  attr(:card, :map, required: true)
  attr(:me, :string, required: true)

  def result_box(assigns) do
    assigns = assign(assigns, :look, settled_tone(assigns.card.answer_kind))

    ~H"""
    <div
      class={["mt-5 rounded-[13px] border px-3.5 py-3 [animation:mk-in_.25s]", @look.bg, @look.border]}
      data-testid="result-box"
      data-tone={@look.tone}
    >
      <div class="flex items-center gap-2.5">
        <.state_square entry={@look} size={:sm} testid="result-icon" />
        <div class={["text-[13px] font-extrabold", @look.fg]}>
          {done_title(@card, @me)}
        </div>
      </div>
      <div class="mt-1.5 text-[12.5px] font-medium text-[#3a382f]">
        <span :if={note(@card)} data-testid="result-words">{words(@card, note(@card), @me)}</span>
        {done_text(@card)}
      </div>
    </div>
    """
  end

  defp note(%{answer: %{"note" => note}}) when is_binary(note) and note != "", do: note
  defp note(_card), do: nil

  # What was written with the answer, said as the reader's own or by the name of who wrote it.
  defp words(%{answered_by_id: me}, note, me),
    do: gettext("Your words: \"{$note}\".", note: note)

  defp words(card, note, _me),
    do:
      gettext("{$who} wrote: \"{$note}\".",
        who: capitalized(person(card.answered_by)),
        note: note
      )

  defp done_title(card, me) do
    who = if card.answered_by_id == me, do: gettext("You"), else: person(card.answered_by)

    title =
      case card.answer_kind do
        :approved ->
          gettext("{$who} approved it {$ago}", who: who, ago: WorkflowParts.ago(card.answered_at))

        :rejected ->
          gettext("{$who} rejected it {$ago}", who: who, ago: WorkflowParts.ago(card.answered_at))

        :changes ->
          gettext("{$who} sent it back {$ago}",
            who: who,
            ago: WorkflowParts.ago(card.answered_at)
          )

        _answered ->
          gettext("{$who} answered {$ago}", who: who, ago: WorkflowParts.ago(card.answered_at))
      end

    capitalized(title)
  end

  defp capitalized(text) do
    {first, rest} = String.split_at(text, 1)
    String.upcase(first) <> rest
  end

  defp done_text(%{answer_kind: :approved, purpose: purpose} = card)
       when purpose in [:level, :share, :alert, :extension],
       do: Card.answered_text(card, :approved)

  defp done_text(%{answer_kind: :approved, purpose: :hub, decision: %{"tried_on" => page}})
       when is_binary(page),
       do: gettext("The call runs once in the window that asked, and its answer shows there.")

  defp done_text(%{answer_kind: :approved, purpose: :hub}),
    do: gettext("The agent may make the call it asked for.")

  defp done_text(%{answer_kind: :approved, decision: decision} = card) do
    case {Card.on_reject(decision), run_state(card)} do
      {_on_reject, ended} when ended in [:succeeded, :warned, :failed, :cancelled] ->
        run_ended(ended, card)

      {{"group", _to, _rule}, _state} ->
        gettext("The group counted this approval. Follow the run from \"Open the run\".")

      {_on_reject, :waiting} ->
        gettext("The run went on and waits now. Follow it from \"Open the run\".")

      _going ->
        gettext("The run is going on. Follow it from \"Open the run\".")
    end
  end

  defp done_text(%{answer_kind: :rejected, decision: decision}), do: Card.rejected_text(decision)

  defp done_text(%{answer_kind: :changes}),
    do: gettext("The run went back. It asks again when it is ready.")

  defp done_text(%{purpose: :cap}), do: gettext("The cap was raised and model calls go on.")

  defp done_text(%{purpose: :extension}),
    do: gettext("The extension that asked was told the answer.")

  defp done_text(card) do
    case Recover.answered(card) do
      nil -> gettext("The run went on with the answer.")
      way -> Recover.then_line(way) <> "."
    end
  end

  # The state of the card's run, read with the deck (`MishkaAutomation.Wait`'s `run_state`).
  defp run_state(%{run_state: state}) when is_atom(state), do: state
  defp run_state(_card), do: nil

  defp run_ended(:warned, %{run_ended_on: outcome, run_ended_at: step})
       when is_binary(outcome) and is_binary(step),
       do:
         gettext(
           ~s(The run went on and finished with a warning: "{$step}" ended with "{$outcome}". See why from "Open the run".),
           step: step,
           outcome: MishkaAutomation.PipeKind.name(outcome)
         )

  defp run_ended(:warned, _card),
    do: gettext("The run went on and finished with a warning. See why from \"Open the run\".")

  defp run_ended(:succeeded, _card),
    do: gettext("The run went on and finished. Read it from \"Open the run\".")

  defp run_ended(:failed, _card),
    do: gettext("The run went on and failed later. See why from \"Open the run\".")

  defp run_ended(:cancelled, _card),
    do: gettext("The run went on and was stopped later. Read it from \"Open the run\".")

  @doc "What the page loads of the run a card belongs to, all in the deck's own read."
  @spec run_loads() :: [atom()]
  def run_loads,
    do: [
      :run_state,
      :run_of_bot,
      :workflow_archived,
      :run_ended_on,
      :run_ended_at,
      :run_reached,
      :run_stopped_short
    ]

  @doc """
  The steps the card said would follow (`decision["next"]`), each with whether its run went
  through it: `nil` while the run may still reach it (and on a card kept without its steps' groups),
  `true` or `false` once the run ended. A run that ended on an outcome nothing follows adds the
  other steps after that end (`run_stopped_short`), which did not run: the card names only those up to
  the next one that asks a person.
  """
  @spec next_steps(map()) :: [{map(), boolean() | nil}]
  def next_steps(%{decision: decision} = card) do
    reached = Map.get(card, :run_reached)

    ended? =
      card.state != :open and is_list(reached) and
        run_state(card) in [:succeeded, :warned, :failed, :cancelled]

    next = (decision || %{})["next"] || []

    for(step <- next, do: {step, if(ended?, do: ran?(step, reached))}) ++
      if(ended?, do: left_out(card, Enum.map(next, & &1["id"]) ++ reached), else: [])
  end

  # The steps after the one a run ended on that are not among `known`, in the workflow's order: the
  # first ones by name, the rest by their number.
  @left_out 12
  defp left_out(
         %{run_stopped_short: %{"from" => from, "steps" => steps, "edges" => edges}},
         known
       ) do
    left = RunPage.after_step(from, edges || []) -- known
    names = for %{"id" => id} = step <- steps, id in left, do: step["name"] || id

    for name <- first_names(Enum.split(names, @left_out)), do: {%{"text" => name}, false}
  end

  defp left_out(_card, _known), do: []

  defp first_names({names, []}), do: names

  defp first_names({names, more}),
    do: names ++ [gettext("{$count} more", count: length(more))]

  # A for-each keeps its steps' answers behind its own (`<group>__each`), so its steps ran when it did.
  defp ran?(%{"id" => "" <> id, "group" => "" <> group}, reached),
    do: id in reached or (group <> "__each") in reached

  defp ran?(_older_card, _reached), do: nil

  @doc """
  What answering yes leads to: the card's own sentence (`decision["risk"]`), else one sentence
  from its next steps (`decision["next"]`), the first that makes something public, cannot be taken
  back or reaches outside the site, else nil. A step the yes does not surely lead to (`"later"`) is
  left out: its word stands beside it in the list.
  """
  @spec risk(map() | nil) :: String.t() | nil
  def risk(%{"risk" => "" <> _ = risk}), do: risk

  def risk(%{"next" => [_ | _] = next}) do
    next
    |> Enum.reject(&(&1["later"] == true))
    |> Enum.find_value(fn
      %{"effect" => "public", "text" => step} ->
        gettext("If you approve, \"{$step}\" makes it public.", step: step)

      %{"effect" => "risky", "text" => step} ->
        gettext("If you approve, \"{$step}\" cannot be taken back.", step: step)

      %{"effect" => "outside", "text" => step} ->
        gettext("If you approve, \"{$step}\" reaches outside the site.", step: step)

      _own ->
        nil
    end)
  end

  def risk(_decision), do: nil

  @whole_days 259_200

  @doc ~s(How long is left until `until`, as the design says it, in whole units counted down: "45 s", "52 min", "2 h 10 min", "50 h 3 min", and whole days from three days on: "3 days".)
  @spec left(DateTime.t(), DateTime.t()) :: String.t()
  def left(%DateTime{} = until, now \\ DateTime.utc_now()) do
    case max(DateTime.diff(until, now), 0) do
      seconds when seconds < 60 ->
        left_words(:seconds, n: seconds)

      seconds when seconds < 3600 ->
        left_words(:minutes, n: div(seconds, 60))

      seconds when seconds < @whole_days ->
        left_words(:hours, h: div(seconds, 3600), m: div(rem(seconds, 3600), 60))

      seconds ->
        gettext(".input {$count :number}\n.match $count\none {{1 day}}\n* {{{$count} days}}",
          count: div(seconds, 86_400)
        )
    end
  end

  defp left_words(:seconds, bindings), do: gettext("{$n} s", bindings)
  defp left_words(:minutes, bindings), do: gettext("{$n} min", bindings)
  defp left_words(:hours, bindings), do: gettext("{$h} h {$m} min", bindings)

  @doc """
  The time left until `until` that counts down in the browser, in the words of `left/2`: the
  core's countdown (`MishkaCmsCoreWeb.Live.Admin.LivePage.countdown/1`), which every admin page
  ticks with the core's `Countdown` hook, so the host imports nothing for Automation. The server
  draws `left/2`'s text, so the first paint (and a page with no JavaScript) says what it always
  said; the hook rewrites it every second from the end time, with no message from the server, in
  `left/2`'s own translations handed as the countdown's `seconds`, `minutes` and `hours` (no
  `days`, so hours count past a day, "50 h 3 min", as `left/2` does). From three days on `left/2`
  says whole days, a plural the browser cannot pick for every language, so the countdown's
  `within` keeps that text until less than three days are left. When the server moves the end,
  the new end is read on the next patch.

  `text` is the translated sentence the time sits in, with `%{left}` where it goes
  (`gettext("Soonest: {$time} left", time: "%{left}")`); only the time ticks. `warn` is a number
  of seconds: while less is left the element carries `data-warning` (its `data-[warning]:`
  classes turn on as it ticks).

      <Parts.time_left id={"card-left-" <> card.id} until={card.until} warn={Parts.warn()} />
  """
  attr(:id, :string, required: true)
  attr(:until, DateTime, required: true)

  attr(:text, :string,
    default: "%{left}",
    doc: "the translated sentence the time sits in, `%{left}` where it goes"
  )

  attr(:warn, :integer, default: nil, doc: "seconds left under which it carries `data-warning`")
  attr(:class, :any, default: nil)
  attr(:rest, :global)

  @spec time_left(map()) :: Phoenix.LiveView.Rendered.t()
  def time_left(assigns) do
    [before, rest_text] = String.split(assigns.text, "%{left}", parts: 2)

    assigns =
      assign(assigns,
        before: before,
        rest_text: rest_text,
        left: left(assigns.until),
        within: @whole_days
      )

    ~H"""
    {@before}<LivePage.countdown
      id={@id}
      at={@until}
      warn={@warn}
      seconds={left_words(:seconds, n: "%{s}")}
      minutes={left_words(:minutes, n: "%{m}")}
      hours={left_words(:hours, h: "%{h}", m: "%{m}")}
      within={@within}
      class={@class}
      {@rest}
    >{@left}</LivePage.countdown>{@rest_text}
    """
  end

  @doc """
  The rows of "If you approve, this happens next": each of `next_steps/1` as `{step, ran, number}`,
  and the card's `then` as `{text, nil, nil}`, over the steps that run only after the card's own step
  ends.
  """
  @spec next_rows(map()) :: [{map() | String.t(), boolean() | nil, pos_integer() | nil}]
  def next_rows(%{decision: decision} = card) do
    rows = for {{step, ran}, n} <- card |> next_steps() |> Enum.with_index(1), do: {step, ran, n}
    {now, later} = Enum.split_while(rows, fn {step, _ran, _n} -> step["later"] != true end)

    case decision["then"] do
      text when is_binary(text) -> now ++ [{text, nil, nil} | later]
      _none -> now ++ later
    end
  end

  @doc "The word of a step's effect in \"If you approve, this happens next\"."
  @spec effect_word(String.t() | nil) :: String.t()
  def effect_word("public"), do: gettext("public")
  def effect_word("outside"), do: gettext("outside")
  def effect_word("risky"), do: gettext("risky")
  def effect_word("change"), do: gettext("change")
  def effect_word("read"), do: gettext("only reads")
  def effect_word("model"), do: gettext("asks a model")
  def effect_word("agent"), do: gettext("asks a coding agent")
  def effect_word(_own), do: gettext("changes nothing")

  @doc "The tone of a step's effect chip."
  @spec effect_tone(String.t() | nil) :: atom()
  def effect_tone("public"), do: :warn
  def effect_tone("outside"), do: :info
  def effect_tone("risky"), do: :bad
  def effect_tone(_other), do: :mute

  @doc """
  The page of the coding job a card came from, for its "Open the coding job" button: the job whose
  agent asked (`MishkaAutomation.Coding.Tasks.Ask`), or the one a step of its run gave away, which
  the card keeps as `job_path`. nil for a card of no coding job, and the button is not drawn.
  """
  @spec coding_job_path(map()) :: String.t() | nil
  def coding_job_path(%{
        purpose: :extension,
        decision: %{"extension" => @coding, "link" => "/" <> _rest = path}
      }),
      do: path

  def coding_job_path(%{decision: %{"job_path" => "/" <> _rest = path}}), do: path
  def coding_job_path(_card), do: nil

  @doc """
  The editor of the record an agent's card is about (`MishkaAutomation.Hub.Asked`, its
  `"about"`'s `"link"`), only an address on this site: nil for none, or for one that starts `//`.
  """
  @spec editor_link(map()) :: String.t() | nil
  def editor_link(%{decision: %{"about" => %{"link" => "/" <> rest = link}}}),
    do: if(String.starts_with?(rest, ["/", "\\"]), do: nil, else: link)

  def editor_link(_card), do: nil

  @doc "The word of a refusal's kind of reason."
  @spec reason_word(atom() | nil) :: String.t() | nil
  def reason_word(:wrong), do: gettext("It is wrong")
  def reason_word(:not_now), do: gettext("Not now")
  def reason_word(:should_not), do: gettext("It should not do this")
  def reason_word(:other), do: gettext("Something else")
  def reason_word(_none), do: nil

  @doc "The four kinds of reason a refusal picks from: key, word, sentence."
  @spec reasons() :: [{String.t(), String.t(), String.t()}]
  def reasons,
    do: [
      {"wrong", gettext("It is wrong"), gettext("A fact, a number or the result is not right.")},
      {"not_now", gettext("Not now"), gettext("It may be right, but this is the wrong time.")},
      {"should_not", gettext("It should not do this"),
       gettext("This action is outside what it may do.")},
      {"other", gettext("Something else"), gettext("Say it in your own words below.")}
    ]

  @doc """
  The options of a question card: the choices of its form's one choice field, else nil (the page
  then draws each field of the form).
  """
  @spec options(map()) :: {String.t(), [map()]} | nil
  def options(%{
        decision: %{"form" => %{"fields" => [%{"name" => name, "options" => [_ | _] = options}]}}
      }),
      do: {name, Enum.map(options, &option/1)}

  def options(_card), do: nil

  defp option(%{"value" => value} = option),
    do: %{
      value: to_string(value),
      label: option["label"] || to_string(value),
      note: option["note"] || option["help"]
    }

  defp option(value), do: %{value: to_string(value), label: to_string(value), note: nil}

  @doc "The fields of a question card's form, when it is not one choice."
  @spec fields(map()) :: [map()]
  def fields(%{decision: %{"form" => %{"fields" => fields}}}) when is_list(fields), do: fields
  def fields(_card), do: []
end
