# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.LessonRows do
  @moduledoc """
  The rows of the Lessons section of Checks and learning (#338, design board Checks), the template of
  `MishkaAutomation.LessonRow`'s table, one shape a tab:

    * proposed: the lesson, which opens what it comes from, the places it may reach to pick one of,
      Approve and Dismiss;
    * active: the lesson, where it reaches and what it changed in a few words, which opens the rest;
    * retired: the lesson struck through, when it was retired, by whom and why, and Bring back.

  The buttons are for a person who may decide (`MishkaAutomation.Learning.Lessons.may_decide?/1`);
  another reads who does. Every press is the section's (`phx-target="#lessons"`,
  `MishkaAutomationWeb.Checks.Lessons`), and the place picked goes with Approve.

  ## Test ids

  `lessons-row` (with `data-tab`), `lessons-site`, `lessons-open`, `lessons-place`, `lessons-approve`,
  `lessons-dismiss`, `lessons-reach`, `lessons-effect` (`data-verdict`), `lessons-back`,
  `lessons-tried`, `lessons-untried`,
  `lessons-loading`, `lessons-empty` (`lessons-empty-next`), `lessons-none` (`lessons-none-every`), `lessons-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Learning.{Effect, Lessons, Proposals}
  alias MishkaAutomation.Spend.Words, as: Spend
  alias MishkaAutomationWeb.Checks.Path
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Knowledge.Words
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaAutomationWeb.Trust.When
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @section "#lessons"
  @soft "flex w-full items-center gap-2.5 rounded-xl border border-[#f0efea] bg-[#faf9f6] px-3 py-2 text-left max-[640px]:flex-wrap"
  @button "mk-b2 inline-flex h-[30px] cursor-pointer items-center gap-1.5 rounded-[10px] border px-[13px] text-xs font-bold phx-click-loading:opacity-60 max-[640px]:h-11"
  @plain "border-[#ecebe6] bg-white text-[#3a382f]"

  @impl true
  def name, do: :lesson_rows

  @impl true
  def label, do: gettext("Lessons")

  @impl true
  def icon, do: "hero-light-bulb"

  @impl true
  def description, do: gettext("One row a lesson made of what people refused")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading in [:initial, :loading] and state.loading_type != :more)
      |> assign(:tab, tab(state))
      |> assign(:kept?, kept?(state))

    ~H"""
    <div id={@static.id}>
      <div :if={@loading?} class="mk-late flex flex-col gap-[7px]" data-testid="lessons-loading">
        <span :for={_ <- 1..3} class="mk-skel h-[52px] rounded-xl"></span>
      </div>
      <div :if={@failed?}>{render_error(assigns)}</div>
      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col gap-2", @loading? && "mk-stale"]}
      >
        <.render_item
          :for={{id, record} <- @stream}
          id={id}
          record={record}
          static={@static}
          state={@state}
        />
      </div>
      <.nothing
        :if={@empty? and !@failed? and !@loading? and !@kept?}
        tab={@tab}
        tabs={Lessons.tabs(@state.current_user)}
      />
      <Components.list_state
        :if={@empty? and !@failed? and !@loading? and @kept?}
        status={:empty}
        title={gettext("No lesson here matches")}
        text={gettext("Other lessons may stand under the other views.")}
        testid="lessons-none"
      >
        <:action>
          <Components.action_button
            phx-click="every"
            phx-target="#lessons"
            data-testid="lessons-none-every"
          >
            {gettext("Show every lesson")}
          </Components.action_button>
        </:action>
      </Components.list_state>
      <div :if={@state.has_more?} class="mt-2.5 flex" data-testid="lessons-more">
        <Helpers.load_more static={@static} state={@state} myself={@myself} />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  defp tab(state) do
    given = to_string(Helpers.filter_value(state, :tab))
    Enum.find(Lessons.tabs(), :proposed, &(Atom.to_string(&1) == given))
  end

  defp kept?(state),
    do:
      Enum.any?(
        [:q, :workflow, :step, :check, :kind, :worse],
        &(Helpers.filter_value(state, &1) not in [nil, ""])
      )

  attr(:tab, :atom, required: true)
  attr(:tabs, :list, required: true, doc: "those the person has")

  defp nothing(assigns) do
    {title, text} = empty(assigns.tab)
    to = if assigns.tab == :active, do: :proposed, else: :active
    assigns = assign(assigns, title: title, text: text, to: to, section: @section)

    ~H"""
    <div
      class="flex flex-col items-center gap-1.5 rounded-xl border border-dashed border-[#e1dfd8] px-3 py-[30px] text-center"
      data-testid="lessons-empty"
    >
      <span
        :if={@tab == :proposed}
        class="flex size-10 items-center justify-center rounded-xl bg-[#edf7f1] text-[#177a53]"
      >
        <Components.glyph name="check" size={18} stroke="2.2" />
      </span>
      <div class="text-[13.5px] font-bold text-[#17161a]">{@title}</div>
      <div class="max-w-[340px] text-[12.5px] font-medium leading-[1.5] text-[#6f6d68]">{@text}</div>
      <Components.action_button
        :if={@to in @tabs}
        phx-click="lessons"
        phx-target={@section}
        phx-value-tab={@to}
        class="mt-1"
        data-testid="lessons-empty-next"
      >
        {if @to == :proposed,
          do: gettext("See what is proposed"),
          else: gettext("See the active ones")}
      </Components.action_button>
    </div>
    """
  end

  defp empty(:proposed) do
    {gettext("No lesson waits for you"),
     gettext(
       "A lesson is proposed when people refuse the answers of one step. The nightly job reads them at {$time}, the site's own time, and what it proposes comes here for your yes.",
       time: Calendar.strftime(Time.new!(Proposals.hour(), 0, 0), "%H:%M")
     )}
  end

  defp empty(:active),
    do:
      {gettext("No lesson is active"),
       gettext("Approve a proposed one, and the next run in its reach reads it.")}

  defp empty(:retired),
    do:
      {gettext("No lesson is retired"),
       gettext(
         "A lesson that stopped helping is retired from its drawer. It stays here and can come back."
       )}

  @impl true
  def render_item(%{record: %{tab: tab, lesson: lesson}} = assigns) do
    assigns =
      assign(assigns,
        tab: tab,
        lesson: lesson,
        new?: TableTemplate.just_arrived?(assigns.record),
        decides?: Lessons.may_decide?(assigns.state.current_user),
        site: site(assigns.state.current_user, lesson)
      )

    ~H"""
    <div
      id={@id}
      class={[@new? && "[animation:mk-in_.2s]"]}
      data-testid="lessons-row"
      data-tab={@tab}
      data-lesson={@lesson.id}
    >
      <.proposed :if={@tab == :proposed} id={@id} lesson={@lesson} site={@site} />
      <.active :if={@tab == :active} lesson={@lesson} site={@site} />
      <.retired :if={@tab == :retired} lesson={@lesson} decides?={@decides?} site={@site} />
    </div>
    """
  end

  # A master on All sites sees whose each one is.
  defp site(%{site_id: nil}, %{site_id: site_id}), do: Words.site_name(site_id)
  defp site(_of_the_site, _lesson), do: nil

  attr(:id, :string, required: true)
  attr(:lesson, :map, required: true)
  attr(:site, :string, default: nil)

  defp proposed(assigns) do
    assigns = assign(assigns, section: @section, button: @button, plain: @plain)

    ~H"""
    <form
      id={@id <> "-answer"}
      phx-submit="approve"
      phx-target={@section}
      class="rounded-[13px] border border-[#ecebe6] bg-white px-3.5 py-3"
    >
      <input type="hidden" name="request" value={@lesson.request_id} />
      <input type="hidden" name="site" value={@lesson.site_id} />
      <div :if={@site} class="mb-1.5">
        <Components.site_label name={@site} testid="lessons-site" />
      </div>
      <.words lesson={@lesson} tab={:proposed} serif />
      <p
        :if={@lesson.tried}
        class="m-0 mt-1.5 text-[11.5px] font-medium leading-[1.5] text-[#3a382f]"
        data-testid="lessons-tried"
      >
        {@lesson.tried.line || gettext("It is being tried on the workflow's examples now.")}
        <span class="text-[#6f6d68]">{trial_cost(@lesson.tried)}</span>
      </p>
      <p
        :if={is_nil(@lesson.tried)}
        class="m-0 mt-1.5 text-[11.5px] font-medium leading-[1.5] text-[#6f6d68]"
        data-testid="lessons-untried"
      >
        {gettext("Not tried on examples. Open it to see why.")}
      </p>
      <div class="mt-2"><Path.marks path={Path.lesson(:proposed, @lesson.tried)} small /></div>
      <div class="mt-2.5 flex flex-wrap items-center gap-1.5">
        <label class="inline-flex min-w-0 items-center gap-1.5 text-[11px] font-semibold text-[#6f6d68] max-[640px]:w-full">
          <span class="flex-none">{gettext("Reaches")}</span>
          <select
            name="to"
            class="h-[30px] min-w-0 max-w-[320px] cursor-pointer truncate rounded-[9px] border border-[#ecebe6] bg-[#faf9f6] py-0 ps-2.5 pe-8 text-xs font-semibold text-[#3a382f] max-[640px]:h-11 max-[640px]:flex-1"
            data-testid="lessons-place"
          >
            <option
              :for={place <- @lesson.places}
              value={place.value}
              selected={place.value == @lesson.asked}
              title={place.line}
            >
              {reach(place)}
            </option>
          </select>
        </label>
        <span class="ms-auto inline-flex items-center gap-1.5">
          <button
            type="submit"
            class={[@button, "border-[#cfe9dc] bg-[#edf7f1] text-[#177a53]"]}
            phx-disable-with={gettext("Approving…")}
            data-testid="lessons-approve"
          >
            {gettext("Approve")}
          </button>
          <button
            type="button"
            phx-click="dismiss"
            phx-value-id={@lesson.request_id}
            phx-value-site={@lesson.site_id}
            phx-target={@section}
            class={[@button, @plain]}
            data-testid="lessons-dismiss"
          >
            {gettext("Dismiss")}
          </button>
        </span>
      </div>
    </form>
    """
  end

  # A place by what it is and its name, since a workflow and its project may be called the same.
  defp reach(%{value: "step", name: name}), do: gettext("this step: {$name}", name: name)
  defp reach(%{value: "workflow", name: name}), do: gettext("this workflow: {$name}", name: name)

  defp reach(%{value: "repository", name: name}),
    do: gettext("this repository: {$name}", name: name)

  defp reach(%{value: "project" <> _id, name: name}),
    do: gettext("the project: {$name}", name: name)

  defp reach(%{name: name}), do: name

  attr(:lesson, :map, required: true)
  attr(:tab, :atom, required: true)
  attr(:serif, :boolean, default: false)

  defp words(assigns) do
    assigns = assign(assigns, section: @section, font: Components.serif_font())

    ~H"""
    <button
      type="button"
      phx-click="open"
      phx-value-id={@lesson.id}
      phx-target={@section}
      class="mk-row -mx-1 -my-0.5 block w-full cursor-pointer rounded-[9px] border-0 bg-transparent px-1 py-0.5 text-left"
      title={gettext("See why it was proposed")}
      data-testid="lessons-open"
    >
      <span class={["block text-[17px] font-medium leading-[1.3] text-[#17161a]", @font]}>
        {@lesson.text}
      </span>
      <span class="mt-1 block text-[11.5px] font-medium text-[#6f6d68]">{from(@lesson)}</span>
    </button>
    """
  end

  defp from(%{source: source, workflow: workflow}),
    do:
      [source, workflow || gettext("its workflow is not known")]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" · ")

  @doc "What the trial of a proposed lesson costs: a run of its suite, with its price once it is known."
  @spec trial_cost(map()) :: String.t()
  def trial_cost(%{line: line, cost: %Decimal{} = cost}) when is_binary(line),
    do:
      gettext("A trial costs a run of the suite, this one {$money}.", money: Spend.cost(cost, 0))

  def trial_cost(_tried), do: gettext("A trial costs a run of the suite.")

  attr(:lesson, :map, required: true)
  attr(:site, :string, default: nil)

  defp active(assigns) do
    assigns =
      assign(assigns,
        section: @section,
        soft: @soft,
        verdict: Effect.verdict(assigns.lesson.effect)
      )

    ~H"""
    <button
      type="button"
      phx-click="open"
      phx-value-id={@lesson.id}
      phx-target={@section}
      class={["mk-row cursor-pointer", @soft]}
      data-testid="lessons-open"
    >
      <span class="min-w-0 flex-auto text-[12.5px] font-semibold text-[#17161a] max-[640px]:basis-full">
        {@lesson.text}
      </span>
      <Components.site_label :if={@site} name={@site} testid="lessons-site" />
      <Components.chip class="max-w-[180px] bg-white" testid="lessons-reach">
        <span class="truncate">{@lesson.place}</span>
      </Components.chip>
      <span
        class={[
          "flex-none whitespace-nowrap rounded-full px-[9px] py-[3px] text-[10.5px] font-bold",
          tone(@verdict)
        ]}
        data-testid="lessons-effect"
        data-verdict={@verdict}
      >
        {Effect.short(@lesson.effect)}
      </span>
    </button>
    """
  end

  defp tone(:less), do: "bg-[#fbeef1] text-[#a23a52]"
  defp tone(:told), do: "bg-[#f2f1fc] text-[#4f4bcc]"
  defp tone(:early), do: "bg-[#f2f1ec] text-[#5c5a54]"

  attr(:lesson, :map, required: true)
  attr(:decides?, :boolean, required: true)
  attr(:site, :string, default: nil)

  defp retired(assigns) do
    assigns = assign(assigns, section: @section, soft: @soft, button: @button, plain: @plain)

    ~H"""
    <div class={@soft}>
      <span class="min-w-0 flex-auto max-[640px]:basis-full">
        <span class="block text-[12.5px] font-semibold text-[#5c5a54] line-through">
          {@lesson.text}
        </span>
        <span
          class="block text-[11px] font-medium text-[#6f6d68]"
          title={When.title(@lesson.at, @lesson.site_id)}
        >
          {retired_line(@lesson)}
        </span>
      </span>
      <Components.site_label :if={@site} name={@site} testid="lessons-site" />
      <Components.chip class="max-w-[180px] bg-white" testid="lessons-reach">
        <span class="truncate">{@lesson.place}</span>
      </Components.chip>
      <button
        :if={@decides?}
        type="button"
        phx-click="back"
        phx-value-id={@lesson.id}
        phx-value-site={@lesson.site_id}
        phx-target={@section}
        class={[@button, @plain, "flex-none"]}
        data-testid="lessons-back"
      >
        <Components.glyph name="undo" size={12} stroke="2" />{gettext("Bring back")}
      </button>
    </div>
    """
  end

  defp retired_line(%{at: nil}), do: gettext("Retired")

  defp retired_line(%{site_id: site_id, at: at, by: nil}),
    do: gettext("Retired {$when}, its end date", when: When.text(at, site_id))

  defp retired_line(%{site_id: site_id, at: at, by: by, why: why}) when why in [nil, ""],
    do: gettext("Retired {$when} by {$who}", when: When.text(at, site_id), who: by)

  defp retired_line(%{site_id: site_id, at: at, by: by, why: why}),
    do:
      gettext("Retired {$when} by {$who}: {$why}",
        when: When.text(at, site_id),
        who: by,
        why: why
      )
end
