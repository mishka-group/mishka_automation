# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Assistant.Talk do
  @moduledoc """
  What the Assistant tab draws of the talk (`MishkaAutomationWeb.AI.AssistantTab`), the same in the
  page editor and on the board Editor: a message of each kind, and the sentences of a site or a page
  where nobody can ask. What stands over the talk is `MishkaAutomationWeb.AI.Assistant.Head`.

  A person's message is a violet bubble with their name and round initials beside it; an answer is a card
  with the round "AI", which says under a line what it changed: its revision, how many changes, Restore, and
  each change in a sentence.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{AnswerFix, OtherDocument, Pictures}
  alias MishkaAutomation.People
  alias MishkaAutomation.Resources.Actions.EndAnswer
  alias MishkaAutomation.Scope
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.Builder.NewComponent
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Decisions.Press
  alias MishkaCmsBuilderWeb.Live.Panels
  alias MishkaCmsBuilderWeb.Paths

  attr(:testid, :string, required: true)
  slot(:inner_block, required: true)
  slot(:way)

  @doc "A sentence on why something is not there, with the way on."
  def notice(assigns) do
    ~H"""
    <div
      data-testid={@testid}
      role="note"
      class="rounded-[12px] border border-(--pb-border) bg-(--pb-subtle) px-3 py-2.5 text-[12.5px] font-medium text-(--pb-text-2)"
    >
      <p>{render_slot(@inner_block)}</p>
      <div :if={@way != []} class="mt-2 flex flex-wrap gap-2">{render_slot(@way)}</div>
    </div>
    """
  end

  attr(:standing, :any, required: true)
  attr(:person, :map, required: true)
  attr(:site_id, :string, required: true)

  @doc "Why nobody answers on this site, and where it is set, for who may set it."
  def missing(%{standing: {:error, why, sentence}} = assigns) do
    way = way(why, may_set?(why, assigns.person, assigns.site_id))
    assigns = assign(assigns, why: why, sentence: sentence, way: way)

    ~H"""
    <.notice testid="assistant-missing">
      {@sentence}
      {if is_nil(@way) and @why != :no_door,
        do: gettext("Ask someone who may change Automation's settings.")}
      <:way :if={@way}>
        <.link href={elem(@way, 1)} class={link_class()}>{elem(@way, 0)}</.link>
      </:way>
    </.notice>
    """
  end

  defp way(:no_model, true),
    do: {gettext("Set a model for the assistant"), Routes.settings_path("models")}

  defp way(:step_off, true),
    do: {gettext("Open the Agent step"), Routes.step_type_path("ai.agent")}

  defp way(_why, _may_set?), do: nil

  defp may_set?(:no_model, person, site_id),
    do: Scope.may?(MishkaAutomation.ModelJob, :set, person, site_id)

  defp may_set?(:step_off, person, site_id),
    do: Ash.can?({MishkaAutomation.StepTypeSwitch, :turn_on}, person, tenant: site_id)

  defp may_set?(_why, _person, _site_id), do: false

  @doc "The look of a link that is a small button."
  @spec link_class() :: String.t()
  def link_class,
    do:
      "inline-flex h-7 items-center rounded-[8px] border border-(--pb-border) bg-(--pb-float) px-2.5 text-[11px] font-bold text-(--pb-focus) no-underline hover:bg-(--pb-subtle) max-md:h-11"

  attr(:page?, :boolean, required: true)

  @doc "A talk with nothing said yet: what can be asked."
  def empty(%{page?: true} = assigns) do
    ~H"""
    <div
      data-testid="assistant-empty"
      class="rounded-[12px] border border-dashed border-(--pb-border-dashed) px-3 py-3 text-[12.5px] font-medium text-(--pb-text-hint)"
    >
      <p>
        {gettext(
          "Say what should be different here, in your own words. The assistant changes it in the editor, and nothing goes live until you publish."
        )}
      </p>
      <p class="mt-2">
        {gettext(
          ~s(Such as: "Make the first heading shorter, and add a line under it with our opening hours: 9 to 5, Monday to Friday.")
        )}
      </p>
      <p class="mt-2">
        {gettext("Choose an element first, and \"this\" means that one.")}
      </p>
      <p class="mt-2">
        {gettext("It can use the pictures of your media library and the components of your site.")}
      </p>
    </div>
    """
  end

  def empty(assigns) do
    ~H"""
    <div
      data-testid="assistant-empty"
      class="rounded-[12px] border border-dashed border-(--pb-border-dashed) px-3 py-3 text-[12.5px] font-medium text-(--pb-text-hint)"
    >
      <p>
        {gettext(
          "Say what the workflow should do, in your own words. The assistant writes it into this draft, and nothing goes live until you publish."
        )}
      </p>
      <p class="mt-2">
        {gettext(~s(Such as: "Every Monday collect the new posts and send me a summary to approve."))}
      </p>
    </div>
    """
  end

  attr(:message, :map, required: true)
  attr(:writer, :string, required: true)
  attr(:about, :map, default: nil, doc: "the step or the element it is about")

  attr(:revision, :integer,
    default: nil,
    doc: "which of the answers that changed something it is"
  )

  attr(:newest?, :boolean, required: true, doc: "whether it is the newest answer")
  attr(:undo, :atom, required: true, doc: "`:there`, `:undone`, `:gone` or nil")
  attr(:may_undo?, :boolean, required: true)
  attr(:may_ask?, :boolean, required: true, doc: "whether this page can ask now")
  attr(:sure, :any, required: true)
  attr(:budget, :string, default: nil, doc: "where the budget is that held it")
  attr(:turns, :map, required: true)
  attr(:writes, :map, default: nil)
  attr(:slow?, :boolean, required: true)
  attr(:may_stop?, :boolean, required: true)

  attr(:card, :map,
    default: nil,
    doc: "the card it waits on (`MishkaAutomation.AI.Assistant.Card`)"
  )

  attr(:page?, :boolean, required: true)
  attr(:target, :any, required: true)
  slot(:answer, doc: "the box that answers a question back")

  @doc "One message: what a person asked, or what the assistant answered."
  def message(%{message: %{role: :person}} = assigns) do
    ~H"""
    <li
      id={"assistant-message-#{@message.id}"}
      data-testid="assistant-message"
      data-role="person"
      class="flex flex-row-reverse items-start gap-2"
    >
      <span
        aria-hidden="true"
        class="grid size-[26px] flex-none place-items-center rounded-full bg-(--pb-inverse) text-[10px] font-bold text-(--pb-on-inverse)"
      >
        {People.initials(@writer)}
      </span>
      <div class="min-w-0 max-w-[84%] rounded-[12px] bg-[linear-gradient(140deg,var(--pb-focus-from),var(--pb-focus))] px-3 py-2.5 text-(--pb-on-signal)">
        <div class="flex flex-wrap items-center gap-x-2 gap-y-0.5">
          <span class="text-[11px] font-bold">{@writer}</span>
          <.tag :if={@about} about={@about} class="opacity-90" />
        </div>
        <p
          dir="auto"
          class="mt-1 whitespace-pre-wrap break-words text-[12.5px] font-medium leading-[1.55]"
          phx-no-format
        >{@message.text}</p>
      </div>
    </li>
    """
  end

  def message(assigns) do
    ~H"""
    <li
      id={"assistant-message-#{@message.id}"}
      data-testid="assistant-message"
      data-role="assistant"
      data-state={@message.state}
      class="flex items-start gap-2"
    >
      <span
        aria-hidden="true"
        class="grid size-[26px] flex-none place-items-center rounded-full bg-(--pb-focus-soft-2) text-[10px] font-bold text-(--pb-focus)"
      >
        AI
      </span>
      <div class={[
        "min-w-0 max-w-[calc(100%-34px)] flex-auto rounded-[12px] border px-3 py-2.5",
        look(@message.state)
      ]}>
        <div class="flex flex-wrap items-center gap-x-2 gap-y-1">
          <span class="text-[11px] font-bold text-(--pb-focus)">{@writer}</span>
          <.tag :if={@about} about={@about} class="text-(--pb-text-muted)" />
          <span
            :if={mark(@message)}
            class={["rounded-[20px] px-2 py-0.5 text-[10.5px] font-bold", mark_look(@message.state)]}
          >
            {mark(@message)}
          </span>
        </div>

        <.work
          :if={@message.state == :working}
          turns={@turns}
          writes={@writes}
          slow?={@slow?}
          may_stop?={@may_stop?}
          card={@card}
          target={@target}
        />

        <p
          :if={@message.text not in [nil, ""]}
          data-testid="assistant-text"
          dir="auto"
          class="mt-1 whitespace-pre-wrap break-words text-[12.5px] font-medium text-(--pb-ink)"
          phx-no-format
        >{bare(@message.text)}</p>

        <.pictures
          :if={@message.pictures != []}
          pictures={@message.pictures}
          pick?={@newest? and @may_ask?}
          id={@message.id}
          target={@target}
        />
        <.changed :if={@message.changed != []} {assigns} />
        <.trial :if={is_map(@message.trial)} trial={@message.trial} target={@target} />
        <.tried :if={@message.note || @message.tried != []} message={@message} />
        <.apart
          :if={set_apart(@message) != []}
          lines={set_apart(@message)}
          yes?={@newest? and @may_ask?}
          id={@message.id}
          target={@target}
        />
        <.next :if={@message.state != :working} {assigns} />

        <div :if={@answer != []} class="mt-2.5">{render_slot(@answer)}</div>

        <p :if={@message.changed == [] and paid?(@message.cost)} class="mt-1.5 text-end">
          <.cost cost={@message.cost} />
        </p>
      </div>
    </li>
    """
  end

  attr(:pictures, :list, required: true)
  attr(:pick?, :boolean, required: true, doc: "whether a press answers the question now")
  attr(:id, :string, required: true)
  attr(:target, :any, required: true)

  # The pictures a question is about: a press answers it with that one.
  defp pictures(assigns) do
    ~H"""
    <ul
      data-testid="assistant-pictures"
      aria-label={gettext("Pictures to pick from")}
      class="m-0 mt-2 grid list-none grid-cols-2 gap-2 p-0"
    >
      <li :for={picture <- @pictures} class="min-w-0">
        <button
          type="button"
          phx-click="picture"
          phx-value-id={@id}
          phx-value-picture={picture["id"]}
          phx-target={@target}
          disabled={not @pick?}
          data-testid="assistant-picture"
          aria-label={gettext("Use this picture: {$name}", name: picture["name"])}
          class="flex w-full flex-col overflow-hidden rounded-[10px] border border-(--pb-border) bg-(--pb-float) p-0 text-start enabled:cursor-pointer enabled:hover:border-(--pb-focus-line-3) phx-click-loading:opacity-60"
        >
          <img
            src={picture["thumb"]}
            alt=""
            loading="lazy"
            class="aspect-[4/3] w-full bg-(--pb-subtle) object-cover"
          />
          <span
            dir="auto"
            class="block w-full truncate px-2 py-1.5 text-[11px] font-semibold text-(--pb-text-2)"
          >
            {picture["name"]}
          </span>
        </button>
      </li>
    </ul>
    """
  end

  attr(:about, :map, required: true)
  attr(:class, :any, default: nil)

  @doc """
  The step or the element a message is about, in one short word: an element's tag, as the canvas names
  it, else the name the person knows it by. A screen reader reads the name.
  """
  def tag(assigns) do
    ~H"""
    <span class={["min-w-0 truncate font-mono text-[10.5px] font-semibold", @class]}>
      <span class="sr-only">{gettext("About \"{$step}\"", step: @about["name"])}</span>
      <span aria-hidden="true" title={@about["name"]}>{@about["tag"] || @about["name"]}</span>
    </span>
    """
  end

  defp look(:asks), do: "border-(--pb-focus-line-3) bg-(--pb-focus-soft-4)"

  defp look(state) when state in [:stopped, :failed],
    do: "border-(--pb-warning-line) bg-(--pb-subtle)"

  defp look(_state), do: "border-(--pb-border) bg-(--pb-subtle)"

  defp mark(%{state: :asks}), do: gettext("It asks you")
  defp mark(%{state: :stopped}), do: gettext("Stopped before it was done")
  defp mark(%{state: :failed}), do: gettext("It could not finish")
  defp mark(_message), do: nil

  defp mark_look(:asks), do: "bg-(--pb-focus-soft-2) text-(--pb-focus)"
  defp mark_look(_state), do: "bg-(--pb-warning-soft) text-(--pb-warning)"

  attr(:cost, :any, required: true)

  # The sum alone is seen; what it is, is read aloud and stands on hover.
  defp cost(assigns) do
    assigns =
      assign_new(assigns, :sum, fn ->
        if paid?(assigns.cost), do: Words.cost(assigns.cost, 0, 3)
      end)

    ~H"""
    <span
      :if={@sum}
      data-testid="assistant-cost"
      title={gettext("This answer cost {$cost}", cost: @sum)}
      class="whitespace-nowrap text-[10px] font-medium text-(--pb-text-hint)"
    >
      <span class="sr-only">{gettext("This answer cost {$cost}", cost: @sum)}</span>
      <span aria-hidden="true">{@sum}</span>
    </span>
    """
  end

  defp paid?(%Decimal{} = cost), do: Decimal.positive?(cost)
  defp paid?(_none), do: false

  ## What it does now

  attr(:turns, :map, required: true)
  attr(:writes, :map, default: nil)
  attr(:slow?, :boolean, required: true)
  attr(:may_stop?, :boolean, required: true)
  attr(:card, :map, default: nil)
  attr(:target, :any, required: true)

  defp work(assigns) do
    ~H"""
    <div class="mt-1.5 flex flex-col gap-1.5">
      <ul class="m-0 flex list-none flex-col gap-1 p-0" data-testid="assistant-doing">
        <li
          :for={line <- doing(@turns)}
          class="flex items-start gap-1.5 text-[12px] font-medium text-(--pb-text-3)"
        >
          <span class="mt-0.5 flex-none text-(--pb-success)">
            <Components.glyph name="check" size={12} />
          </span>
          {line}
        </li>
      </ul>
      <p
        :if={@writes && String.trim(@writes.text) != ""}
        class="whitespace-pre-wrap break-words text-[12.5px] font-medium text-(--pb-ink)"
        phx-no-format
      >{bare(@writes.text)}</p>
      <.asks :if={@card} {@card} target={@target} />
      <div class="flex items-center gap-2 text-[12px] font-semibold text-(--pb-text-hint)">
        <span
          :if={is_nil(@card)}
          class="size-[13px] flex-none animate-spin rounded-full border-2 border-(--pb-focus-line-5) border-t-(--pb-focus-from) motion-reduce:animate-none"
        />
        <span class="flex-auto">
          {if @card,
            do: gettext("The assistant waits, and goes on after the answer."),
            else: gettext("The assistant reads the draft and writes a change…")}
        </span>
        <button
          :if={@may_stop?}
          type="button"
          phx-click="stop"
          phx-target={@target}
          data-testid="assistant-stop"
          class={[quiet(), "phx-click-loading:opacity-60"]}
        >
          {gettext("Stop")}
        </button>
      </div>
      <p
        :if={@slow? and is_nil(@card)}
        data-testid="assistant-slow"
        class="text-[11.5px] font-medium text-(--pb-text-hint)"
      >
        {gettext(
          "It takes longer than most. It ends by itself after 3 minutes, and what it changed by then stays in the draft."
        )}
      </p>
    </div>
    """
  end

  attr(:card, :map, required: true)
  attr(:may?, :boolean, required: true)
  attr(:who, :string, required: true)
  attr(:decisions?, :boolean, required: true)
  attr(:target, :any, required: true)

  # The card that stands in Decisions, answered here: it says the same, and a press holds for it as read.
  defp asks(assigns) do
    ~H"""
    <section
      data-testid="assistant-card"
      aria-label={gettext("The assistant asks")}
      class="rounded-[10px] border border-(--pb-focus-line-3) bg-(--pb-focus-soft-4) px-[11px] py-[9px]"
    >
      <h4 dir="auto" class="m-0 text-[12.5px] font-bold text-(--pb-ink)">{@card.title}</h4>
      <p
        :if={@card.decision["body"]}
        dir="auto"
        tabindex="0"
        class="mt-1 max-h-44 overflow-y-auto whitespace-pre-wrap break-words text-[12px] font-medium text-(--pb-text-2)"
        phx-no-format
      >{@card.decision["body"]}</p>
      <.live_component
        :for={{component, place} <- Enum.with_index(@card.decision["components"] || [])}
        module={NewComponent}
        id={"assistant-card-#{@card.id}-#{place}"}
        component={component}
        site_id={@card.site_id}
      />
      <p
        :if={not @may?}
        data-testid="assistant-card-who"
        class="mt-2 text-[12px] font-medium text-(--pb-text-2)"
      >
        {gettext("It waits for an answer of {$who}.", who: @who)}
      </p>
      <div class="mt-2 flex flex-wrap items-center gap-2">
        <button
          :for={{answer, label} <- [{"yes", gettext("Yes")}, {"no", gettext("No")}]}
          :if={@may?}
          type="button"
          phx-click="card"
          phx-value-id={@card.id}
          phx-value-version={Press.version(@card)}
          phx-value-answer={answer}
          phx-target={@target}
          data-testid={"assistant-card-#{answer}"}
          class={[
            quiet(),
            "min-w-14 phx-click-loading:opacity-60",
            answer == "yes" && "border-(--pb-focus) text-(--pb-focus)"
          ]}
        >
          {label}
        </button>
        <.link
          :if={@decisions?}
          href={Routes.decisions_path(@card.id)}
          target="_blank"
          rel="noopener"
          data-testid="assistant-card-open"
          class={[link_class(), "ms-auto"]}
        >
          {gettext("Open in Decisions")}
        </.link>
      </div>
    </section>
    """
  end

  defp quiet,
    do:
      "h-[30px] flex-none rounded-[8px] border border-(--pb-border) bg-(--pb-float) px-3 text-[11.5px] font-bold text-(--pb-text-2) hover:bg-(--pb-subtle) max-md:h-11"

  @changes ["workflows.apply", "builder:document:apply", "page.details"]

  # One line for each thing it did, two alike in a row once.
  defp doing(turns) do
    turns
    |> Enum.sort()
    |> Enum.flat_map(&elem(&1, 1))
    |> Enum.map(&did/1)
    |> Enum.dedup()
  end

  defp did(%{"tool" => "workflows.read_graph"}), do: gettext("Read the draft")
  defp did(%{"tool" => "builder:document:read"}), do: gettext("Read the draft")
  defp did(%{"tool" => "workflows.step_types"}), do: gettext("Looked for the steps it needs")
  defp did(%{"tool" => "media.find"}), do: gettext("Looked for a picture in the media library")
  defp did(%{"tool" => "components.find"}), do: gettext("Looked for a component of the site")
  defp did(%{"tool" => "pages.find"}), do: gettext("Looked for another page or a layout")
  defp did(%{"tool" => "workflows.check"}), do: gettext("Checked the draft")

  defp did(%{"tool" => "components.add", "state" => state}) when state in ["ran", "approved"],
    do: gettext("Made a new component")

  defp did(%{"tool" => "components.add"}), do: gettext("Wrote a new component")

  defp did(%{"tool" => "page.details", "arguments" => %{"input" => none}}) when none == %{},
    do: gettext("Read the title and the description")

  defp did(%{"tool" => "workflows.try", "state" => "started"}), do: gettext("Tries the draft")
  defp did(%{"tool" => "workflows.try"}), do: gettext("Tried the draft in the sandbox")

  defp did(%{"tool" => tool, "state" => state})
       when tool in @changes and state in ["ran", "approved"],
       do: gettext("Changed the draft")

  defp did(%{"tool" => tool, "state" => "started"}) when tool in @changes,
    do: gettext("Sends a change to the draft")

  defp did(%{"tool" => tool}) when tool in @changes,
    do: gettext("A change was not right, and it tries again")

  defp did(_call), do: gettext("Looked something up")

  ## What changed

  defp changed(assigns) do
    lines = Enum.zip_with(assigns.message.changed, parts(assigns.message), &{&1, place(&2)})
    assigns = assign(assigns, :lines, lines)

    ~H"""
    <section
      class="mt-2.5 border-t border-(--pb-border) pt-2.5"
      data-testid="assistant-changed"
      aria-label={gettext("What changed in the draft")}
    >
      <div class="flex items-center gap-2">
        <span
          :if={@revision}
          data-testid="assistant-revision"
          class={[
            "flex-none rounded-[6px] bg-(--pb-focus-soft-2) px-1.5 py-0.5 font-mono text-[10.5px] font-bold text-(--pb-focus)",
            @undo == :undone && "line-through opacity-70"
          ]}
        >
          r{@revision}
        </span>
        <span class="flex min-w-0 flex-1 flex-wrap items-baseline gap-x-1.5 text-[11px] font-medium text-(--pb-text-muted)">
          <span class="whitespace-nowrap">
            {gettext(
              ".input {$count :number}\n.match $count\none {{{$count} change}}\n* {{{$count} changes}}",
              count: length(@lines)
            )}
          </span>
          <.cost cost={@message.cost} />
        </span>
        <span
          :if={@undo == :undone}
          data-testid="assistant-undone"
          class="flex-none rounded-[20px] border border-(--pb-border) px-2.5 py-0.5 text-[10.5px] font-bold text-(--pb-text-3)"
        >
          {gettext("Taken back")}
        </span>
        <button
          :if={
            @undo == :there and @may_undo? and @message.state != :working and
              not sure?(@sure, @message)
          }
          type="button"
          phx-click="undo"
          phx-value-id={@message.id}
          phx-target={@target}
          data-testid="assistant-undo"
          title={gettext("Take back what this answer changed")}
          class="inline-flex h-[26px] flex-none items-center gap-[5px] rounded-[7px] border border-(--pb-border) bg-(--pb-float) px-2 text-[11px] font-bold text-(--pb-text-2) hover:border-(--pb-focus-line-3) hover:text-(--pb-focus) max-md:h-11 max-md:px-3"
        >
          <Panels.icon name={:undo} size={11} /> {gettext("Restore")}
        </button>
      </div>
      <.lines lines={@lines} target={@target} />
      <.draft
        :for={draft <- @message.drafts}
        draft={draft}
        message={@message}
        may_undo?={@may_undo? and @message.state != :working}
        target={@target}
      />
      <div
        :if={sure?(@sure, @message)}
        data-testid="assistant-undo-sure"
        role="alert"
        class="mt-2 border-t border-(--pb-divider) pt-2"
      >
        <p class="text-[12px] font-medium text-(--pb-text-2)">
          {gettext(
            ".input {$count :number}\n.match $count\none {{One change was made after this one. It is taken back too.}}\n* {{{$count} changes were made after this one. They are taken back too.}}",
            count: elem(@sure, 2)
          )}
        </p>
        <div class="mt-2 flex flex-wrap gap-2">
          <button
            type="button"
            phx-click="undo_all"
            phx-value-id={@message.id}
            phx-target={@target}
            class={[quiet(), "text-(--pb-danger)"]}
          >
            {gettext("Take them back")}
          </button>
          <button type="button" phx-click="keep" phx-target={@target} class={quiet()}>
            {gettext("Keep them")}
          </button>
        </div>
      </div>
    </section>
    """
  end

  attr(:draft, :map, required: true)
  attr(:message, :map, required: true)
  attr(:may_undo?, :boolean, required: true)
  attr(:target, :any, required: true)

  # What it wrote beside the document has no undo step there, so it is taken back by itself.
  defp draft(assigns) do
    ~H"""
    <div
      data-testid="assistant-draft"
      class="mt-1.5 flex items-center gap-2 border-t border-(--pb-divider) pt-1.5 text-[11.5px] font-medium text-(--pb-text-2)"
    >
      <span class="min-w-0 flex-1">{wrote(@draft)}</span>
      <a
        :if={OtherDocument.another?(@draft) and not (@draft["taken_back"] == true)}
        href={draft_path(@draft)}
        target="_blank"
        rel="noopener"
        data-testid="assistant-draft-open"
        class={[quiet(), "inline-flex items-center"]}
      >
        {gettext("Open the draft")}
      </a>
      <span
        :if={@draft["taken_back"]}
        data-testid="assistant-draft-back"
        class="flex-none rounded-[20px] border border-(--pb-border) px-2.5 py-0.5 text-[10.5px] font-bold text-(--pb-text-3)"
      >
        {gettext("Taken back")}
      </span>
      <button
        :if={@may_undo? and not (@draft["taken_back"] == true)}
        type="button"
        phx-click="draft_back"
        phx-value-id={@message.id}
        phx-value-draft={@draft["draft_id"]}
        phx-target={@target}
        data-testid="assistant-draft-undo"
        class={[quiet(), "inline-flex items-center gap-[5px]"]}
      >
        <Panels.icon name={:undo} size={11} /> {gettext("Take it back")}
      </button>
    </div>
    """
  end

  defp wrote(%{"kind" => "layout", "name" => name}),
    do: gettext("The layout {$name}, in a draft of its own", name: name)

  defp wrote(%{"name" => name}),
    do: gettext("The page {$name}, in a draft of its own", name: name)

  defp wrote(_of_the_open_page), do: gettext("Title, description and share picture, in the draft")

  defp draft_path(%{"kind" => kind, "id" => id, "draft_id" => draft_id}),
    do: Paths.builder_path(kind, id) <> "?" <> URI.encode_query(draft_id: draft_id)

  defp sure?({:undo, id, _more}, %{id: id}), do: true
  defp sure?(_sure, _message), do: false

  # One part a sentence; a message kept without them has none to choose.
  defp parts(%{parts: parts, changed: changed}),
    do: parts ++ List.duplicate(%{}, max(length(changed) - length(parts), 0))

  defp place(%{"step" => id}) when is_binary(id), do: {"step", id}
  defp place(%{"group" => id}) when is_binary(id), do: {"group", id}
  defp place(%{"pipe" => id}) when is_binary(id), do: {"pipe", id}
  defp place(%{"element" => id}) when is_binary(id), do: {"element", id}
  defp place(_none), do: nil

  attr(:lines, :list, required: true, doc: "`{sentence, {part, id} | nil}`")
  attr(:target, :any, required: true)

  # Lines on parts of the draft: a press chooses the part on the canvas.
  defp lines(assigns) do
    ~H"""
    <ul class="m-0 mt-1 flex list-none flex-col p-0">
      <li :for={{sentence, place} <- @lines}>
        <button
          :if={place}
          type="button"
          phx-click="show"
          phx-value-part={elem(place, 0)}
          phx-value-id={elem(place, 1)}
          phx-target={@target}
          title={gettext("Show it on the canvas")}
          class="-mx-1.5 w-[calc(100%+12px)] rounded-[7px] border-none bg-transparent px-1.5 py-1 text-start text-[11.5px] font-medium leading-[1.5] text-(--pb-text-3) underline-offset-[3px] hover:underline hover:bg-(--pb-focus-soft) hover:text-(--pb-focus) max-md:min-h-11"
        >
          {sentence}
        </button>
        <span
          :if={is_nil(place)}
          class="block py-1 text-[11.5px] font-medium leading-[1.5] text-(--pb-text-3)"
        >
          {sentence}
        </span>
      </li>
    </ul>
    """
  end

  ## What a try did

  attr(:trial, :map,
    required: true,
    doc: "`MishkaAutomation.Builder.Trial`'s, as the answer keeps it"
  )

  attr(:target, :any, required: true)

  # Each step in the sandbox's own words, read from the run; the sentence above is the model's.
  defp trial(assigns) do
    ~H"""
    <section
      class="mt-2.5 rounded-[10px] border border-(--pb-border) bg-(--pb-subtle) px-[11px] py-[9px]"
      data-testid="assistant-trial"
      data-state={@trial["state"]}
    >
      <div class="flex flex-wrap items-center justify-between gap-x-2 gap-y-1">
        <h4 class="m-0 text-[10.5px] font-bold text-(--pb-text-hint)">
          {gettext("What the try in the sandbox did")}
        </h4>
        <.link
          href={Routes.run_path(@trial["run_id"])}
          data-testid="assistant-trial-run"
          class={link_class()}
        >
          {gettext("Run \#{$n}", n: @trial["number"])}
        </.link>
      </div>
      <ol class="m-0 mt-1 flex list-none flex-col p-0">
        <li
          :for={step <- @trial["steps"]}
          data-testid="assistant-trial-step"
          data-state={step["state"]}
          class="flex flex-col gap-0.5 border-t border-(--pb-divider) py-1.5 first:border-t-0"
        >
          <div class="flex items-start justify-between gap-2">
            <button
              type="button"
              phx-click="show"
              phx-value-part="step"
              phx-value-id={step["step"]}
              phx-target={@target}
              title={gettext("Show it on the canvas")}
              class="min-w-0 border-none bg-transparent p-0 text-start text-[12px] font-semibold text-(--pb-text-2) underline decoration-(--pb-border-hover) underline-offset-2 hover:text-(--pb-focus) max-md:min-h-11"
            >
              {step["name"]}
            </button>
            <span class={["flex-none text-[11px] font-bold", trial_look(step["state"])]}>
              {trial_word(step["state"])}
            </span>
          </div>
          <p
            :if={step["detail"]}
            class="break-words text-[11.5px] font-medium text-(--pb-text-3)"
          >
            {step["detail"]}
          </p>
        </li>
      </ol>
      <p
        :if={@trial["error"] && not Enum.any?(@trial["steps"], &(&1["state"] == "failed"))}
        class="mt-1 text-[11.5px] font-medium text-(--pb-danger)"
      >
        {@trial["error"]}
      </p>
    </section>
    """
  end

  defp trial_word("done"), do: gettext("Done")
  defp trial_word("written"), do: gettext("Written down, not done")
  defp trial_word("answered"), do: gettext("Answered by the sandbox")
  defp trial_word("not_well"), do: gettext("Ran, and did not go well")
  defp trial_word("failed"), do: gettext("Failed")
  defp trial_word("waits"), do: gettext("Still going")
  defp trial_word(_skipped), do: gettext("Not reached")

  defp trial_look("done"), do: "text-(--pb-success)"
  defp trial_look("not_well"), do: "text-(--pb-warning)"
  defp trial_look("failed"), do: "text-(--pb-danger)"
  defp trial_look(state) when state in ["written", "answered"], do: "text-(--pb-focus)"
  defp trial_look(_state), do: "text-(--pb-text-hint)"

  ## What it could not do

  attr(:message, :map, required: true)

  defp tried(assigns) do
    ~H"""
    <section class="mt-2.5" data-testid="assistant-tried">
      <h4 class="m-0 text-[10.5px] font-bold text-(--pb-text-hint)">
        {if @message.state == :working,
          do: gettext("What it tried last"),
          else: gettext("What it could not do, and why")}
      </h4>
      <p :if={@message.note} class="mt-1 text-[12px] font-medium text-(--pb-text-2)">
        {@message.note}
      </p>
      <p :for={line <- @message.tried} class="mt-1 text-[12px] font-medium text-(--pb-text-2)">
        {line}
      </p>
    </section>
    """
  end

  ## What a fix of a changed answer may not do by itself

  defp set_apart(%{about: %{"apart" => lines}}) when is_list(lines), do: lines
  defp set_apart(_message), do: []

  attr(:lines, :list, required: true)
  attr(:yes?, :boolean, required: true, doc: "whether this page can say yes to it now")
  attr(:id, :string, required: true)
  attr(:target, :any, required: true)

  defp apart(assigns) do
    ~H"""
    <section
      class="mt-2.5 rounded-[10px] border border-(--pb-warning-line) px-[11px] py-[9px]"
      data-testid="assistant-apart"
    >
      <h4 class="m-0 text-[10.5px] font-bold text-(--pb-warning)">
        {gettext("Not done: it goes further than reading the new answer")}
      </h4>
      <p :for={line <- @lines} class="mt-1 text-[12px] font-medium text-(--pb-text-2)">{line}</p>
      <button
        :if={@yes?}
        type="button"
        phx-click="apart"
        phx-value-id={@id}
        phx-target={@target}
        data-testid="assistant-apart-yes"
        class={["mt-2", quiet(), "phx-click-loading:opacity-60"]}
      >
        {gettext("Yes, do this too")}
      </button>
    </section>
    """
  end

  ## What the person does next

  # The lines are the Audit's when the answer ended, so only the newest answer shows them; the Audit
  # tab always has today's.
  # What holds nothing up is told in three lines at most: "See all in Audit" has the rest.
  defp next(assigns) do
    to_do = if assigns.undo == :undone, do: [], else: assigns.message.to_do
    {tries, rest} = Enum.split_with(to_do, & &1["try"])
    {first, later} = Enum.split_with(rest, &EndAnswer.missing?/1)

    assigns =
      assign(assigns,
        first: held(first),
        later: later |> held() |> Enum.take(3),
        try?:
          not assigns.page? and first == [] and assigns.undo != :undone and
            (tries != [] or assigns.message.changed != []),
        again?: assigns.may_ask? and is_nil(assigns.budget) and nothing_done?(assigns.message),
        old_answers: old_answers(assigns),
        library?: library?(assigns),
        said: if(assigns.undo != :undone, do: said_next(assigns.message, assigns.page?))
      )

    ~H"""
    <section
      :if={
        @newest? and
          (@said || @first != [] || @later != [] || @budget || @again? || @library?)
      }
      class="mt-2.5"
      data-testid="assistant-next"
    >
      <h4 class="m-0 text-[10.5px] font-bold text-(--pb-text-hint)">
        {gettext("What you do next")}
      </h4>
      <p :if={@said} class="mt-1 text-[12px] font-medium text-(--pb-text-2)">{@said}</p>
      <div :if={@first != []} class="mt-1.5" data-testid="assistant-to-do" data-holds="true">
        <p class="text-[12px] font-bold text-(--pb-warning)">
          {gettext("Set this up before you publish")}
        </p>
        <.lines lines={@first} target={@target} />
      </div>
      <div :if={@later != []} class="mt-1.5" data-testid="assistant-to-do" data-holds="false">
        <p class="text-[12px] font-bold text-(--pb-text-3)">{gettext("Worth a look")}</p>
        <.lines lines={@later} target={@target} />
      </div>
      <p
        :if={@old_answers}
        data-testid="assistant-remember"
        class="mt-1 text-[12px] font-medium text-(--pb-text-2)"
      >
        {gettext(
          "\"{$step}\" still remembers the old answer as the good one, so runs stop there until you remember the new one too: choose the step, open its Checks and look at the newest answer.",
          step: @old_answers["name"]
        )}
      </p>
      <div class="mt-1.5 flex flex-wrap gap-2 empty:hidden">
        <button
          :if={@old_answers}
          type="button"
          phx-click="show"
          phx-value-part="step"
          phx-value-id={@old_answers["step"]}
          phx-target={@target}
          class={quiet()}
        >
          {gettext("Show the step")}
        </button>
        <button
          :if={@try? and @may_undo?}
          type="button"
          phx-click="try"
          phx-target={@target}
          data-testid="assistant-try"
          class={quiet()}
        >
          {gettext("Try it in the sandbox")}
        </button>
        <button
          :if={@again?}
          type="button"
          phx-click="ask_again"
          phx-value-id={@message.id}
          phx-target={@target}
          data-testid="assistant-ask-again"
          class={[quiet(), "phx-click-loading:opacity-60"]}
        >
          {gettext("Ask it again")}
        </button>
        <button
          :if={@library?}
          type="button"
          phx-click={Phoenix.LiveView.JS.push("open_sheet", value: %{sheet: "assets"})}
          data-testid="assistant-library"
          class={quiet()}
        >
          {gettext("Open the media library")}
        </button>
        <button
          :if={@first != [] or @later != []}
          type="button"
          phx-click={Phoenix.LiveView.JS.push("set_rail_tab", value: %{tab: "audit"})}
          class={quiet()}
        >
          {gettext("See all in Audit")}
        </button>
      </div>
      <.link
        :if={@budget}
        href={@budget}
        data-testid="assistant-budget"
        class={[link_class(), "mt-1.5"]}
      >
        {gettext("Open the budget")}
      </.link>
    </section>
    """
  end

  # The library is beside a page, for who may change it.
  defp library?(%{page?: page?, may_undo?: may?, message: message}),
    do: page? and may? and message.no_picture

  # The step whose remembered good answers are still the old ones, after a fix that changed the draft.
  defp old_answers(%{undo: :undone}), do: nil
  defp old_answers(%{message: %{changed: []}}), do: nil
  defp old_answers(%{message: message}), do: AnswerFix.of(message)

  # It ended before it was done, or each change it sent was refused: the same words may do it now.
  defp nothing_done?(%{changed: [], state: state}) when state in [:stopped, :failed], do: true

  defp nothing_done?(%{changed: [], state: state, tried: [_refused | _more]})
       when state != :working, do: true

  defp nothing_done?(_message), do: false

  defp held(lines), do: Enum.map(lines, &{&1["message"], place(&1)})

  defp said_next(%{next: next}, _page?) when is_binary(next), do: next

  defp said_next(%{state: :done, changed: [_one | _more]}, true),
    do: gettext("Look at it here, and publish it when it is right.")

  defp said_next(%{state: :done, changed: [_one | _more], to_do: to_do}, false) do
    case Enum.any?(to_do, &EndAnswer.missing?/1) do
      true -> nil
      false -> gettext("Look at it on the canvas, try it in the sandbox, then publish it.")
    end
  end

  defp said_next(_message, _page?), do: nil

  ## Clearing it

  attr(:sure?, :boolean, required: true)
  attr(:page?, :boolean, required: true)
  attr(:target, :any, required: true)

  @doc "Clear the talk, which asks first."
  def clear(assigns) do
    ~H"""
    <button
      :if={not @sure?}
      type="button"
      phx-click="ask_clear"
      phx-target={@target}
      data-testid="assistant-clear"
      class="self-start border-none bg-transparent p-0 text-[11.5px] font-bold text-(--pb-text-hint) underline underline-offset-2 hover:text-(--pb-ink) max-md:min-h-11"
    >
      {gettext("Clear the talk")}
    </button>
    <div
      :if={@sure?}
      role="alert"
      data-testid="assistant-clear-sure"
      class="rounded-[12px] border border-(--pb-border) bg-(--pb-subtle) px-3 py-2.5"
    >
      <p class="text-[12px] font-medium text-(--pb-text-2)">
        {if @page?,
          do: gettext("The talk is deleted for everyone who edits this. The draft stays as it is."),
          else:
            gettext(
              "The talk is deleted for everyone who edits this workflow. The draft stays as it is."
            )}
      </p>
      <div class="mt-2 flex flex-wrap gap-2">
        <button
          type="button"
          phx-click="clear"
          phx-target={@target}
          class={[quiet(), "text-(--pb-danger)"]}
        >
          {gettext("Clear the talk")}
        </button>
        <button type="button" phx-click="keep" phx-target={@target} class={quiet()}>
          {gettext("Keep it")}
        </button>
      </div>
    </div>
    """
  end

  # A model asked for plain sentences still marks a word now and then; the marks are not words.
  # Nor is the id of a picture, while it is being written.
  defp bare(text), do: text |> Pictures.reworded(%{}) |> String.replace(["**", "`"], "")
end
