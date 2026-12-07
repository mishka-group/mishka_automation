# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Decisions.Parts do
  @moduledoc """
  The parts of the Decisions page (#30) and Automation's own entries in its slots
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`, page `automation.decisions`):

    * `:tab`: the deck's tabs, Waiting, Answered and Expired, counted from the deck's counts; a
      plugin's tab is drawn in the deck in their place;
    * `:panel`: a block under "Who may answer" on the chosen card (none of Automation's own);
    * `:card_action`: a button beside the answer buttons (none of Automation's own).

  Registered in `MishkaAutomation.Application`. The function components draw the design's deck
  card, the chosen card's blocks and the rows of "Answered lately".
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.CardClass
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Design
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @page MishkaAutomation.Events.decisions_page()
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

  @doc "The answer's pill: approved green, asked for changes purple, rejected red, answered green."
  @spec answer_entry(atom() | nil) :: map()
  def answer_entry(:approved), do: entry(:ok, gettext("Approved"))
  def answer_entry(:changes), do: entry(:info, gettext("Asked for changes"))
  def answer_entry(:rejected), do: entry(:bad, gettext("Rejected"))
  def answer_entry(:answered), do: entry(:ok, gettext("Answered"))
  def answer_entry(_none), do: entry(:mute, gettext("Ended"))

  defp entry(tone, label), do: Map.merge(Design.tone(tone), %{label: label, pulse: nil})

  @doc "The from line of a card: its workflow, its step and its project."
  @spec from(map()) :: String.t()
  def from(%{decision: decision}) do
    d = decision || %{}

    step =
      case {d["step_number"], d["steps_total"]} do
        {n, total} when is_integer(n) and is_integer(total) ->
          gettext("step %{n} of %{total}", n: n, total: total)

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
  def person(%{email: email}) when not is_nil(email), do: MishkaAutomation.People.display(email)
  def person(_none), do: gettext("someone")

  @doc "A duration in words: 6 min, 2 h, 3 d."
  @spec waited(integer() | nil) :: String.t()
  def waited(nil), do: "—"
  def waited(seconds) when seconds < 60, do: gettext("%{n} s", n: seconds)
  def waited(seconds) when seconds < 3600, do: gettext("%{n} min", n: div(seconds, 60))
  def waited(seconds) when seconds < 86_400, do: gettext("%{n} h", n: div(seconds, 3600))
  def waited(seconds), do: gettext("%{n} d", n: div(seconds, 86_400))

  @doc "How long ago `at` was, in words."
  @spec ago(DateTime.t() | nil) :: String.t()
  def ago(nil), do: ""

  def ago(at) do
    seconds = max(DateTime.diff(DateTime.utc_now(), at), 0)
    gettext("%{time} ago", time: waited(seconds))
  end

  @doc "Seconds left under which a card's time left turns amber, in the browser as it ticks."
  @spec warn() :: pos_integer()
  def warn, do: 3600

  @doc """
  One card of the deck: its kind pill, the time left (or the answer), its title and its from line
  ("Given to {name}" first when it was given). The chosen one has the purple edge; one that just
  arrived is washed once.
  """
  attr(:card, :map, required: true)
  attr(:chosen, :boolean, default: false)
  attr(:fresh, :boolean, default: false)
  attr(:event, :string, default: "pick")

  def deck_card(assigns) do
    ~H"""
    <button
      type="button"
      id={"card-#{@card.id}"}
      phx-click={@event}
      phx-value-id={@card.id}
      data-testid="deck-card"
      data-card={@card.id}
      aria-pressed={to_string(@chosen)}
      class={[
        "flex w-full flex-col gap-1.5 rounded-xl border px-3.5 py-3 text-left",
        @chosen && "border-[#8b87ea] bg-[#faf9ff]",
        !@chosen && "border-[#ecebe6] bg-white hover:bg-[#faf9f6]",
        @fresh && "mk-new"
      ]}
    >
      <span class="flex items-center justify-between gap-2">
        <Components.pill
          :if={@card.state != :expired}
          entry={class_entry(@card.card_class)}
          testid="card-kind"
        />
        <Components.pill
          :if={@card.state == :expired}
          entry={entry(:mute, gettext("Ended"))}
          testid="card-kind"
        />
        <span
          :if={@card.state == :open && @card.until}
          class="text-[11px] font-bold"
          data-testid="card-left"
        >
          <LivePage.countdown
            id={"left-#{@card.id}"}
            at={@card.until}
            done={gettext("ended")}
            warn={warn()}
            class="text-[#5c5a54] data-warning:text-[#8a5a00]"
          />
        </span>
        <span
          :if={@card.state == :answered}
          class={["text-[11px] font-bold", answer_entry(@card.answer_kind).fg]}
        >
          {answer_entry(@card.answer_kind).label}
        </span>
        <span :if={@card.state == :expired} class="text-[11px] font-bold text-[#5c5a54]">
          {gettext("nobody answered")}
        </span>
      </span>
      <span class="text-[13px] font-semibold text-[#17161a]">{@card.title}</span>
      <span class="text-[11.5px] font-medium text-[#6f6d68]" data-testid="card-from">
        <span :if={@card.state == :open && @card.given_to_id}>
          {gettext("Given to %{name}", name: person(@card.given_to))} ·
        </span>
        {from(@card)}
      </span>
    </button>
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

  @doc "The result box of an answered card."
  attr(:card, :map, required: true)
  attr(:me, :string, required: true)

  def result_box(assigns) do
    assigns = assign(assigns, :rejected, assigns.card.answer_kind == :rejected)

    ~H"""
    <div
      class={[
        "rounded-xl border px-4 py-3",
        @rejected && "border-[#f0d5dc] bg-[#fdf4f6] text-[#a23a52]",
        !@rejected && "border-[#cfe9dc] bg-[#f3f8f4] text-[#177a53]"
      ]}
      data-testid="result-box"
    >
      <div class="text-[13px] font-bold">{done_title(@card, @me)}</div>
      <div class="mt-1 text-[12.5px] font-medium">
        <span :if={note(@card)}>{gettext("Your words: \"%{note}\".", note: note(@card))}</span>
        {done_text(@card)}
      </div>
    </div>
    """
  end

  defp note(%{answer: %{"note" => note}}) when is_binary(note) and note != "", do: note
  defp note(_card), do: nil

  defp done_title(card, me) do
    who = if card.answered_by_id == me, do: gettext("You"), else: person(card.answered_by)

    case card.answer_kind do
      :approved -> gettext("%{who} approved it %{ago}", who: who, ago: ago(card.answered_at))
      :rejected -> gettext("%{who} rejected it %{ago}", who: who, ago: ago(card.answered_at))
      :changes -> gettext("%{who} sent it back %{ago}", who: who, ago: ago(card.answered_at))
      _answered -> gettext("%{who} answered %{ago}", who: who, ago: ago(card.answered_at))
    end
  end

  defp done_text(%{answer_kind: :approved}),
    do: gettext("The run is going on. Follow it from \"Open the run\".")

  defp done_text(%{answer_kind: :rejected}),
    do: gettext("The run was stopped. Nothing after this step happened.")

  defp done_text(%{answer_kind: :changes}),
    do: gettext("The run went back. It asks again when it is ready.")

  defp done_text(_card), do: gettext("The run went on with the answer.")

  @doc """
  What answering yes leads to, as one sentence from the card's next steps (`decision["next"]`):
  the first that makes something public, cannot be taken back or reaches outside the site, else nil.
  """
  @spec risk(map() | nil) :: String.t() | nil
  def risk(%{"next" => [_ | _] = next}) do
    Enum.find_value(next, fn
      %{"effect" => "public", "text" => step} ->
        gettext("If you approve, \"%{step}\" makes it public.", step: step)

      %{"effect" => "risky", "text" => step} ->
        gettext("If you approve, \"%{step}\" cannot be taken back.", step: step)

      %{"effect" => "outside", "text" => step} ->
        gettext("If you approve, \"%{step}\" reaches outside the site.", step: step)

      _own ->
        nil
    end)
  end

  def risk(_decision), do: nil

  @doc ~s(How long is left until `until`, as the design says it: "45 s", "52 min", "2 h 10 min", "3 days".)
  @spec left(DateTime.t(), DateTime.t()) :: String.t()
  def left(%DateTime{} = until, now \\ DateTime.utc_now()) do
    case max(DateTime.diff(until, now), 0) do
      seconds when seconds < 60 ->
        gettext("%{n} s", n: seconds)

      seconds when seconds < 3600 ->
        gettext("%{n} min", n: div(seconds + 59, 60))

      seconds when seconds < 86_400 ->
        gettext("%{h} h %{m} min", h: div(seconds, 3600), m: div(rem(seconds, 3600), 60))

      seconds ->
        ngettext("1 day", "%{count} days", div(seconds, 86_400))
    end
  end

  @doc "The word of a step's effect in \"If you approve, this happens next\"."
  @spec effect_word(String.t() | nil) :: String.t()
  def effect_word("public"), do: gettext("public")
  def effect_word("outside"), do: gettext("outside")
  def effect_word("risky"), do: gettext("risky")
  def effect_word("change"), do: gettext("change")
  def effect_word(_own), do: gettext("own notes")

  @doc "The tone of a step's effect chip."
  @spec effect_tone(String.t() | nil) :: atom()
  def effect_tone("public"), do: :warn
  def effect_tone("outside"), do: :info
  def effect_tone("risky"), do: :bad
  def effect_tone(_other), do: :mute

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
