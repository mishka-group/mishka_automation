# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.Parts do
  @moduledoc """
  How One run's page (#57) draws, as function components the page and its tabs share:

    * the step lane and a step's state pill are the core's `MishkaCmsCoreWeb.Live.Admin.Stepper`
      (#57's eight states), drawn from `MishkaAutomationWeb.Run.Page.lane/1`;
    * `record_head/1`, the head of the step record;
    * `log/1`, `io/1`, `config/1` and `cost/1`, the record's tabs (`MishkaAutomation.Hooks.RunPage`
      registers them as `automation.run` `:tab` parts);
    * `steps_table/1`, "What each step did", one line per attempt;
    * `facts/1` and `journal/1`, the right column.

  Every word goes through gettext; every control has a `data-testid`. Times are said in the run's
  site's time zone (`MishkaAutomation.Run.List.zone/1`), as the Control room says them.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.Decisions.People, as: Answerers
  alias MishkaAutomation.Engine.{Errors, Lines}
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Schema.Field
  alias MishkaAutomation.StepType.Condition
  alias MishkaAutomationWeb.Builder.Library
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Control.Trace
  alias MishkaAutomationWeb.Decisions.Press
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Needs
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Run.{Costs, Page, ReceiptLine, StepWords, Words}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{PageParts, Panel, Stepper}

  @cut 1200
  @outside_shown 5

  ## The panel under the lane

  @doc """
  The panel of the run's state under the lane (#57's States): running, waiting for a person,
  failed, finished well, finished in the sandbox, or stopped.
  """
  attr(:run, :map, required: true)
  attr(:lane, :list, required: true)
  attr(:user, :map, required: true)
  attr(:may, :map, required: true)
  attr(:answer, :map, default: %{may?: false, approval?: false, who: nil})
  attr(:held_by, :map, default: nil)
  attr(:outside, :list, default: [], doc: "of `MishkaAutomationWeb.Run.Page.outside/1`")
  attr(:stopped_by, :string, default: nil, doc: "of `MishkaAutomationWeb.Run.Page.stopped_by/2`")
  attr(:needs, :list, default: [], doc: "why it waits (`MishkaAutomationWeb.Needs.of_run/2`)")

  attr(:guarded, :string,
    default: nil,
    doc:
      "the id of a card that came by itself a moment ago (`MishkaAutomationWeb.Decisions.Press`)"
  )

  def panel(assigns) do
    run = assigns.run
    at = Enum.find(assigns.lane, &(&1.id == run.current_step_id))

    assigns =
      assign(assigns,
        kind: (assigns.outside == [] && Page.panel(run)) || :outside,
        at: at,
        at_name: (at && at.name) || run.current_step_name || "",
        begun?: Enum.any?(assigns.lane, & &1.step_run),
        card: Page.card(run),
        timer: Page.timer(run),
        outside_shown: @outside_shown,
        made: Page.made(run),
        ended_on: Page.ended_on(run),
        for_real: Page.for_real(assigns.lane)
      )

    ~H"""
    <div data-testid="run-panel" data-panel={@kind}>
      <.panel_box :if={@kind == :running} tone={:info} icon="play">
        <:title>
          {gettext("Step {$n} of {$total}: {$step}",
            n: (@at && @at.number) || min(@run.steps_done + 1, max(@run.steps_total, 1)),
            total: @run.steps_total,
            step: @at_name
          )}
        </:title>
        <div class="mt-3 h-2 overflow-hidden rounded-full bg-white" data-testid="run-progress">
          <div
            class="mk-stripes h-full rounded-full bg-[#6d69e6]"
            style={"width: #{Page.percent(@run)}%"}
          />
        </div>
        <div class="mt-3 flex flex-wrap gap-x-5 gap-y-1 text-[12px] font-semibold">
          <span>
            {gettext("Elapsed")}
            <span
              class={["ml-1 font-bold text-[#17161a]", Components.mono_font()]}
              data-testid="run-elapsed"
            >
              {MishkaAutomationWeb.Run.Words.duration(@run)}
            </span>
          </span>
          <span title={Costs.title(@run)}>
            {gettext("Cost so far")}
            <span
              class={["ml-1 font-bold text-[#17161a]", Components.mono_font()]}
              data-testid="run-cost-so-far"
            >
              {Costs.text(@run, 3)}
            </span>
          </span>
          <span>
            {gettext("Tokens so far")}
            <span
              class={["ml-1 font-bold text-[#17161a]", Components.mono_font()]}
              data-testid="run-tokens-so-far"
            >
              {Frame.number(@run.tokens)}
            </span>
          </span>
        </div>
      </.panel_box>

      <.panel_box :if={@kind == :waiting} tone={:warn} icon="user">
        <:title>
          {gettext("Waiting for a person: {$step}", step: @at_name)}
        </:title>
        <div :if={@card} class="mt-1" data-testid="run-card">
          <div class="text-[13px] font-bold text-[#17161a]">{card_title(@card)}</div>
          <div
            :if={question(@card)}
            class="mt-0.5 text-[13px] font-medium text-[#17161a]"
            data-testid="run-card-question"
          >
            {question(@card)}
          </div>
          <div
            :if={MishkaAutomation.Decisions.Card.look_name(@card.decision)}
            class="mt-0.5 text-[11.5px] font-bold text-[#4f4bcc]"
            data-testid="run-card-look"
          >
            {MishkaAutomation.Decisions.Card.look_name(@card.decision)}
          </div>
          <div class="mt-0.5 text-[12px] font-medium" data-testid="run-card-context">
            {risk_or_why(@card)}
            <MishkaAutomationWeb.Decisions.Parts.time_left
              :if={@card.until}
              id={"run-card-left-" <> @card.id}
              until={@card.until}
              text={gettext("{$left} left.", left: "%{left}")}
            />
          </div>
        </div>
        <MishkaAutomationWeb.Decisions.Parts.handed_on :if={@card} card={@card} class="mt-2.5">
          <:all>
            <.link
              navigate={Routes.decisions_path(@card.id)}
              class="text-[12px] font-bold text-[#4f4bcc] no-underline"
            >
              {gettext("Show all")}
            </.link>
          </:all>
        </MishkaAutomationWeb.Decisions.Parts.handed_on>
        <p :if={!@card} class="m-0 mt-1 text-[12.5px] font-medium">
          {gettext(
            "The run is parked and costs nothing while it waits. It goes on when one of the people who may answer says yes."
          )}
        </p>
        <p
          :if={@card && @answer.who}
          class="m-0 mt-2 text-[12px] font-semibold"
          data-testid="run-card-who"
        >
          {@answer.who}
        </p>
        <:actions :if={@card}>
          <Components.action_button
            icon="arrow"
            navigate={"/admin/dashboard/automation/decisions?card=" <> @card.id}
            data-testid="run-open-card"
          >
            {gettext("Open the card")}
          </Components.action_button>
          <Components.action_button
            :if={@answer.may? and @answer.approval?}
            phx-click="reject"
            phx-value-id={@card.id}
            phx-value-version={Press.version(@card)}
            data-testid="run-reject"
          >
            {gettext("Reject")}
          </Components.action_button>
          <Components.action_button
            :if={@answer.may? and @answer.approval?}
            variant={:primary}
            icon="check"
            phx-click="approve"
            phx-value-id={@card.id}
            phx-value-version={Press.version(@card)}
            disabled={Press.guarded?(@guarded, @card)}
            data-testid="run-approve"
          >
            {approve_label(@card)}
          </Components.action_button>
        </:actions>
      </.panel_box>

      <.panel_box :if={@kind == :needs} tone={:warn} icon="pause">
        <:title>
          <span data-testid="run-needs-title">{needs_title(@run, @at_name)}</span>
        </:title>
        <Needs.story said={@needs} site_id={@run.site_id} />
        <p class="m-0 mt-2 text-[12.5px] font-medium" data-testid="run-needs-then">
          {needs_then(@run)}
        </p>
        <:actions>
          <Needs.open said={@needs} />
        </:actions>
      </.panel_box>

      <.panel_box :if={@kind == :budget} tone={:warn} icon="pause">
        <:title>
          {gettext("Held by a budget: {$step}", step: @at_name)}
        </:title>
        <div
          :if={@held_by}
          class="mt-1 text-[13px] font-bold text-[#17161a]"
          data-testid="run-held-by"
        >
          {@held_by.title}
        </div>
        <p class="m-0 mt-1 text-[12.5px] font-medium" data-testid="run-held-budget">
          {(@held_by && @held_by.goes_on) ||
            gettext(
              "The run keeps its place. It goes on when the budget is raised or the period ends."
            )}
        </p>
        <:actions :if={@held_by}>
          <Components.action_button
            icon="arrow"
            navigate={@held_by.path}
            data-testid="run-open-budget"
          >
            {gettext("Open the budget")}
          </Components.action_button>
        </:actions>
      </.panel_box>

      <.panel_box :if={@kind == :outside} tone={:info} icon="clock">
        <:title>{gettext("Waits for {$who}", who: hd(@outside).for)}</:title>
        <ul class="m-0 mt-2 flex list-none flex-col gap-2 p-0" data-testid="run-outside">
          <li
            :for={wait <- Enum.take(@outside, @outside_shown)}
            class="flex flex-wrap items-center gap-x-3 gap-y-1 text-[12.5px] font-medium"
            data-testid="run-outside-one"
          >
            <span class="min-w-0 shrink grow basis-[240px] [overflow-wrap:anywhere]">
              <b class="text-[#17161a]">{wait.step}</b>
              <span :if={wait.title} data-testid="run-outside-title">
                {gettext("\"{$title}\".", title: wait.title)}
              </span>
              {wait.text}
              {gettext("With no answer it goes on in")}
              <MishkaCmsCoreWeb.Live.Admin.LivePage.countdown
                id={"run-outside-left-" <> wait.id}
                at={wait.until}
                done={gettext("a moment")}
              />.
            </span>
            <.link
              :if={
                wait.fix && AccessPermissions.match?(@user, %{}, permissions: wait.fix.permissions)
              }
              navigate={wait.fix.path}
              class="flex-none font-bold text-[#4f4bcc] no-underline"
              data-testid="run-outside-fix"
            >
              {wait.fix.label}
            </.link>
            <.link
              :if={wait.path}
              navigate={wait.path}
              class="flex-none font-bold text-[#4f4bcc] no-underline"
              data-testid="run-outside-open"
            >
              {gettext("Open it")}
            </.link>
          </li>
        </ul>
        <p :if={length(@outside) > @outside_shown} class="m-0 mt-2 text-[12px] font-semibold">
          {gettext("and {$count} more", count: length(@outside) - @outside_shown)}
        </p>
      </.panel_box>

      <.panel_box :if={@kind == :timer} tone={:info} icon="clock">
        <:title>
          {gettext("Waits until its time: {$step}", step: @at_name)}
        </:title>
        <div :if={@timer} class="mt-1 text-[12px] font-semibold" data-testid="run-timer">
          {gettext("It goes on by itself in")}
          <MishkaCmsCoreWeb.Live.Admin.LivePage.countdown
            id={"run-timer-left-" <> @timer.id}
            at={@timer.until}
            done={gettext("a moment")}
          />. {gettext("No job runs while it waits.")}
        </div>
      </.panel_box>

      <.panel_box :if={@kind == :failed} tone={:bad} icon="warn">
        <:title>
          {(@at_name == "" && gettext("It failed")) ||
            gettext("Failed at \"{$step}\"", step: @at_name)}
        </:title>
        <p class="m-0 mt-1 text-[12.5px] font-medium">
          {gettext("{$error}. The steps before it are kept, so a new run can start from here.",
            error: String.trim_trailing(Errors.readable(@run.error) || gettext("It stopped"), ".")
          )}
        </p>
        <p
          :if={@held_by[:group]}
          class="m-0 mt-1 text-[12.5px] font-medium"
          data-testid="run-held-by-group"
        >
          <b class="text-[#17161a]">{@held_by.title}.</b> {@held_by.goes_on}
        </p>
        <:below :if={@at && @at.step_run && @at.step_run.error}>
          <pre
            class={[
              Components.dark_block_class(),
              "m-0 mt-3 max-h-[220px] overflow-auto whitespace-pre-wrap break-words rounded-xl px-[13px] py-[11px] text-[11.5px] leading-[1.6] text-[#e8e6f0]",
              Components.mono_font()
            ]}
            data-testid="run-error-detail"
          >{Errors.readable(@at.step_run.error)}</pre>
        </:below>
        <:actions>
          <Components.action_button
            :if={@held_by && !@held_by[:group]}
            icon="arrow"
            navigate={@held_by.path}
            data-testid="run-open-budget"
          >
            {gettext("Open the budget")}
          </Components.action_button>
          <Components.action_button
            :if={@held_by[:group] && @may.edit && MishkaAutomation.Application.builder?()}
            icon="arrow"
            href={@held_by.path}
            class={MishkaAutomationWeb.Components.wide_only()}
            data-testid="run-open-group"
          >
            {@held_by.open}
          </Components.action_button>
          <Components.action_button
            :if={@may.edit and @at != nil and MishkaAutomation.Application.builder?()}
            icon="edit"
            href={
              MishkaAutomationWeb.Routes.builder_path(@run.workflow_id,
                step: @at.id,
                group: @at.group
              )
            }
            class={MishkaAutomationWeb.Components.wide_only()}
            data-testid="run-open-step"
          >
            {gettext("Open the step in the builder")}
          </Components.action_button>
          <Components.action_button
            :if={@may.run and @at != nil}
            variant={:primary}
            icon="play"
            phx-click="restart"
            data-testid="run-restart"
          >
            {gettext("Run again from this step")}
          </Components.action_button>
        </:actions>
      </.panel_box>

      <.panel_box
        :if={@kind == :finished}
        tone={if @run.warned, do: :warn, else: :ok}
        icon={if @run.warned, do: "warn", else: "check"}
      >
        <:title>{finished_title(@run)}</:title>
        <.ended_on line={@ended_on} />
        <p
          class="m-0 mt-1 text-[12.5px] font-medium"
          title={Costs.title(@run)}
          data-testid="run-finished-text"
        >
          {finished_text(@run)}
        </p>
        <.made_list
          :if={@made != [] or @ended_on == nil}
          made={@made}
          nothing={Page.nothing_done(@run)}
        />
      </.panel_box>

      <.panel_box :if={@kind == :sandbox} tone={:blue} icon="shield">
        <:title>{sandbox_title(@for_real)}</:title>
        <.ended_on line={@ended_on} />
        <p class="m-0 mt-1 text-[12.5px] font-medium" data-testid="run-sandbox-text">
          {sandbox_text(@for_real)}
        </p>
        <ul class="m-0 mt-3 flex list-none flex-col gap-1.5 p-0" data-testid="run-would">
          <li
            :for={{step, reached} <- @for_real}
            class="text-[12.5px] font-semibold"
            data-testid="run-for-real"
          >
            ✓ {for_real(step, reached)}
          </li>
          <li
            :for={step <- @lane}
            :if={step.step_run && step.step_run.recorded}
            class="text-[12.5px] font-semibold"
          >
            ✓ {would(step)}
          </li>
          <li :for={line <- @made} class="text-[12.5px] font-semibold">✓ {line.text}</li>
        </ul>
      </.panel_box>

      <.panel_box :if={@kind == :held} tone={:mute} icon="clock">
        <:title>{gettext("Waits its turn")}</:title>
        <p
          class="m-0 mt-1 text-[12.5px] font-medium"
          data-testid="run-held-text"
          data-held-for={@run.held_for}
        >
          {held_text(@run)}
        </p>
      </.panel_box>

      <.panel_box :if={@kind == :stopped} tone={:mute} icon="pause">
        <:title>{stopped_title(@begun?, @at_name)}</:title>
        <p class="m-0 mt-1 text-[12.5px] font-medium" data-testid="run-stopped-text">
          {stopped_text(@begun?, stopped_why(@run, @user, @stopped_by), Page.ago(@run.finished_at))}
          <span :if={@run.error}>{gettext("Why: {$reason}", reason: Errors.readable(@run.error))}</span>
        </p>
        <p
          :if={@run.cut_at_work == true}
          class="m-0 mt-1 text-[12.5px] font-medium"
          data-testid="run-stopped-at-work"
        >
          {at_work_text(@lane)}
        </p>
        <:actions :if={@may.run}>
          <Components.action_button icon="play" phx-click="run_again" data-testid="run-again-panel">
            {gettext("Run again")}
          </Components.action_button>
        </:actions>
      </.panel_box>

      <.panel_box :if={@kind == :skipped} tone={:mute} icon="pause">
        <:title>{gettext("Skipped: a connection it uses is refused")}</:title>
        <p class="m-0 mt-1 text-[12.5px] font-medium" data-testid="run-skipped-text">
          {Errors.readable(@run.error)}
          {gettext("Nothing ran. Test the connection or save a new secret, then run it again.")}
        </p>
        <:actions :if={@may.run}>
          <Components.action_button icon="play" phx-click="run_again" data-testid="run-again-panel">
            {gettext("Run again")}
          </Components.action_button>
        </:actions>
      </.panel_box>
    </div>
    """
  end

  attr(:tone, :atom, required: true)
  attr(:icon, :string, required: true)
  slot(:title, required: true)
  slot(:inner_block)
  slot(:actions)
  slot(:below, doc: "drawn full width under the head, its words and its buttons")

  defp panel_box(assigns) do
    assigns = assign(assigns, :t, Design.tone(assigns.tone))

    ~H"""
    <div class={["rounded-[14px] border p-4", @t.bg, @t.border, @t.fg]}>
      <div class="flex flex-wrap items-start gap-3">
        <span class={[
          "flex size-8 flex-none items-center justify-center rounded-[10px] bg-white",
          @t.fg
        ]}>
          <Components.glyph name={@icon} size={16} />
        </span>
        <div class="min-w-0 flex-[1_1_260px]">
          <div
            class={["text-[14px] font-semibold text-[#17161a]", Components.space_font()]}
            data-testid="run-panel-title"
          >
            {render_slot(@title)}
          </div>
          {render_slot(@inner_block)}
        </div>
        <div :if={@actions != []} class="flex flex-wrap items-center gap-2">
          {render_slot(@actions)}
        </div>
      </div>
      {render_slot(@below)}
    </div>
    """
  end

  attr(:line, :string, default: nil)

  defp ended_on(assigns) do
    ~H"""
    <p
      :if={@line}
      class="m-0 mt-1 text-[12.5px] font-semibold break-words text-[#17161a]"
      data-testid="run-ended-on"
    >
      {@line}
    </p>
    """
  end

  attr(:made, :list, required: true)
  attr(:nothing, :string, default: nil, doc: "why the run did nothing (`Page.nothing_done/1`)")

  defp made_list(assigns) do
    ~H"""
    <ul class="m-0 mt-3 flex list-none flex-col gap-1.5 p-0" data-testid="run-made">
      <li :if={@made == [] and @nothing} class="text-[12.5px] font-semibold">{@nothing}</li>
      <li :if={@made == [] and !@nothing} class="text-[12.5px] font-semibold">
        ✓ {gettext("The last step handed on its result")}
      </li>
      <li :for={line <- @made} class="text-[12.5px] font-semibold" data-testid="run-made-line">
        ✓
        <.link :if={line.link} navigate={line.link} class="underline" data-testid="run-made-link">
          {line.text}
        </.link>
        <span :if={!line.link}>{line.text}</span>
        <span :if={line.detail} class="ml-1 font-medium text-[#6f6d68]">{line.detail}</span>
      </li>
    </ul>
    """
  end

  defp finished_title(%{warned: true, finished_at: at}),
    do: gettext("Finished with a warning {$ago}", ago: Page.ago(at))

  defp finished_title(%{newer_count: count}) when is_integer(count) and count > 0,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Finished well. {$count} newer run started since.}}\n* {{Finished well. {$count} newer runs started since.}}",
        count: count
      )

  defp finished_title(%{finished_at: at}),
    do: gettext("Finished well {$ago}", ago: Page.ago(at))

  defp finished_text(run) do
    [took_text(Page.waited_all(run), run), Page.asked_text(run)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp took_text(nil, run),
    do:
      gettext("It took {$took} and {$cost}.",
        took: Page.took_all(run),
        cost: Costs.cost_words(run)
      )

  defp took_text(waited, run),
    do:
      gettext("It took {$took} of work and {$waited} of waiting, and {$cost}.",
        took: Page.took_all(run),
        waited: waited,
        cost: Costs.cost_words(run)
      )

  @doc """
  Why a held run waits, as its panel says it: the site's "Runs at once on this site", or its
  workflow's own runs at once or its starts a minute (`held_for`); for a trigger's start of a workflow
  whose connection is refused (its `workflow` loaded), that connection.
  """
  @spec held_text(map()) :: String.t()
  def held_text(%{
        started_by_kind: kind,
        workflow: %{skipping_connection_id: id, skipping_name: name}
      })
      when is_binary(id) and kind not in [:person, :workflow],
      do:
        gettext(
          "The connection \"{$name}\" is refused. This run starts by itself, oldest first, once a test of the connection passes or it gets a new secret.",
          name: name
        )

  def held_text(%{held_for: :site, site_id: site_id}),
    do:
      gettext(
        "This site runs at most {$count} at once (Settings, Limits). This run starts by itself when one of them ends, oldest first.",
        count: MishkaAutomation.Settings.Defaults.at_once(site_id)
      )

  def held_text(%{held_for: :per_minute, site_id: site_id}),
    do:
      gettext(
        "The triggers of its workflow start at most {$count} runs a minute (Settings, Triggers). This run starts by itself when its minute comes, oldest first.",
        count: MishkaAutomation.Triggers.Defaults.get("per_minute", site_id)
      )

  def held_text(_run),
    do:
      gettext(
        "The workflow runs as many as it may at once. This run starts by itself when one of them ends, oldest first."
      )

  defp needs_title(%{state: :held, needs_text: what}, _step) when is_binary(what),
    do: gettext("It waits to start: {$what}", what: what)

  defp needs_title(%{state: :held}, _step),
    do: gettext("What it waited for is back: it starts in a moment")

  defp needs_title(%{needs_text: what}, step) when is_binary(what),
    do: gettext("It waits at \"{$step}\": {$what}", step: step, what: what)

  defp needs_title(_run, step),
    do: gettext("What \"{$step}\" waited for is back: it goes on in a moment", step: step)

  defp needs_then(run) do
    case Needs.until(run, run.workflow) do
      nil -> needs_kept(run)
      until -> needs_kept(run) <> " " <> needs_ends(run, until)
    end
  end

  defp needs_kept(%{state: :held}),
    do:
      gettext(
        "Nothing of it has run. It starts by itself, in order, with the input it came with."
      )

  defp needs_kept(_run),
    do:
      gettext(
        "What ran before is kept and does not run again. It goes on by itself from this step."
      )

  defp needs_ends(%{state: :held} = run, until),
    do:
      gettext("It waits until {$when} at most, then it ends.",
        when: Words.day_at(until, DateTime.utc_now(), RunList.zone(run.site_id))
      )

  defp needs_ends(run, until),
    do:
      gettext("It waits until {$when} at most, then the step fails.",
        when: Words.day_at(until, DateTime.utc_now(), RunList.zone(run.site_id))
      )

  defp stopped_title(false, _step), do: gettext("Stopped before it began")
  defp stopped_title(true, step), do: gettext("Stopped at \"{$step}\"", step: step)

  defp stopped_text(false, why, ago),
    do: gettext("{$reason} {$ago}. Nothing of it ran.", reason: why, ago: ago)

  defp stopped_text(true, why, ago),
    do:
      gettext("{$reason} {$ago}. What ran before is kept, and nothing after it happened.",
        reason: why,
        ago: ago
      )

  @doc """
  What "Stop the run" does to `run`, as its window says it: a run that waits its turn never begins,
  and one that waits for a person, a budget or a time has no step that runs now.
  """
  @spec stop_text(map()) :: String.t()
  def stop_text(%{shown_state: :needs, state: :held}),
    do:
      gettext(
        "It waits to start, so nothing of it ran and nothing will. The run is marked as stopped by you, and this cannot be taken back."
      )

  def stop_text(%{shown_state: :held}),
    do:
      gettext(
        "It waits its turn, so nothing of it ran and nothing will. The run is marked as stopped by you, and this cannot be taken back."
      )

  def stop_text(%{shown_state: state}) when state in [:wait, :needs, :budget, :timer],
    do:
      gettext(
        "It waits now, and does not go on. What is done stays done: a post that was published stays public. The run is marked as stopped by you, and this cannot be taken back."
      )

  def stop_text(_run),
    do:
      gettext(
        "The step that is running now is stopped. What is done stays done: a post that was published stays public. The run is marked as stopped by you, and this cannot be taken back."
      )

  @doc "Who stopped a stopped run, `name` or the reader themselves, as the panel says it."
  @spec stopped_why(map(), map(), String.t() | nil) :: String.t()
  def stopped_why(%{stopped_by_id: id}, %{id: id}, _name) when is_binary(id),
    do: gettext("You stopped it")

  def stopped_why(_run, _user, name) when is_binary(name),
    do: gettext("Stopped by {$name}", name: name)

  def stopped_why(_run, _user, _name), do: gettext("It was stopped")

  defp approve_label(%{card_class: "pub"}), do: gettext("Approve and publish")
  defp approve_label(_card), do: gettext("Approve")

  # What answering yes leads to, or why a person decides: "If you approve, \"Publish it\" makes it
  # public." The time left follows it, counting down in the browser.
  # A whole sentence: the time the card has left follows it on the same line.
  defp risk_or_why(%{decision: decision}) do
    said = MishkaAutomationWeb.Decisions.Parts.risk(decision) || why(decision)

    case said && String.ends_with?(unmarked(said), [".", "?", "!"]) do
      false -> said <> "."
      _whole_or_none -> said
    end
  end

  # A stored sentence may close with the isolate of its last value.
  defp unmarked(said), do: said |> MishkaCmsCore.Localized.unmark() |> String.trim_trailing()

  defp why(%{"why" => why}) when is_binary(why) and why != "", do: why
  defp why(_decision), do: nil

  defp card_title(%{title: title}) when is_binary(title) and title != "", do: title
  defp card_title(%{decision: %{"title" => title}}) when is_binary(title), do: title
  defp card_title(%{decision: %{"prompt" => prompt}}) when is_binary(prompt), do: prompt
  defp card_title(_card), do: gettext("A decision waits")

  # What the step asks, when the card's title does not say it.
  defp question(%{decision: %{"prompt" => prompt}} = card) when is_binary(prompt),
    do: if(prompt != card_title(card), do: prompt)

  defp question(_card), do: nil

  # What a stop that came while a step worked may have left behind: nothing takes a call back.
  defp at_work_text(lane) do
    case Enum.any?(lane, &Costs.cut_call?/1) do
      true ->
        gettext("A step was asking its model when it was stopped.") <> " " <> cut_call_text()

      false ->
        gettext(
          "A step was at work when it was stopped. If it was calling an outside service, that service may still have got the call."
        )
    end
  end

  defp cut_call_text,
    do:
      gettext(
        "The model may still have got the call. If it did, your provider may charge for it, and the cost here is only what is known of it."
      )

  ## The step record

  @doc "The head of the step record (#57, section 2)."
  attr(:step, :map, required: true)
  attr(:total, :integer, required: true)
  attr(:picked, :boolean, default: false)
  attr(:builder, :string, default: nil, doc: "the builder's address on this step")
  attr(:run, :map, required: true)
  attr(:items_receipts, :map, default: %{}, doc: "how its items' receipts ended, by status")

  def record_head(assigns) do
    assigns = assign(assigns, :kind, Map.get(assigns.step, :kind, :auto))

    ~H"""
    <div class="flex flex-wrap items-start gap-3" data-testid="run-record-head">
      <Components.kind_tile kind={@kind} size={38} />
      <div class="min-w-0 flex-[1_1_240px]">
        <div class="text-[11px] font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
          <span :if={@step.number}>
            {gettext("Step {$n} of {$total}", n: @step.number, total: @total)}
          </span>
          <span :if={!@picked}>· {gettext("follows the run")}</span>
          <span :if={@picked}>· {gettext("you picked this step")}</span>
        </div>
        <div class={["text-[17px] font-semibold text-[#17161a]", Components.space_font()]}>
          {@step.name}
        </div>
        <div class="text-[11.5px]">
          <MishkaAutomationWeb.StepType.Parts.type_link key={@step.type} testid="run-record-type">
            {kind_words(@kind, @step.type)}
          </MishkaAutomationWeb.StepType.Parts.type_link>
        </div>
        <ReceiptLine.line receipt={@step[:receipt]} class="mt-1.5" />
        <ReceiptLine.items counts={@items_receipts} run={@run} class="mt-1.5" />
      </div>
      <div class="flex flex-wrap items-center gap-2">
        <Stepper.pill state={@step.state} pill={@step[:pill]} testid="run-record-state" />
        <Components.chip testid="run-record-time">{time_chip(@step)}</Components.chip>
        <Components.chip :if={Costs.chip(@step)} testid="run-record-cost">
          {Costs.chip(@step)}
        </Components.chip>
        <Components.chip
          :if={@step.step_run && @step.step_run.recorded && not stand_in?(@step.step_run)}
          testid="run-record-recorded"
        >
          {gettext("recorded, not done")}
        </Components.chip>
        <Components.chip
          :if={@step.step_run && stand_in?(@step.step_run)}
          testid="run-record-stand-in"
        >
          {gettext("stand-in answer")}
        </Components.chip>
        <Components.action_button
          :if={@picked}
          icon="play"
          phx-click="follow_step"
          data-testid="run-follow-step"
        >
          {gettext("Follow the current step")}
        </Components.action_button>
        <Components.action_button
          :if={@builder}
          icon="edit"
          href={@builder}
          class={MishkaAutomationWeb.Components.wide_only()}
          data-testid="run-change-step"
        >
          {gettext("Change this step in the builder")}
        </Components.action_button>
      </div>
    </div>
    """
  end

  defp time_chip(%{state: :run}), do: gettext("running")
  defp time_chip(%{state: :wait}), do: gettext("waits")
  defp time_chip(%{state: :stopped}), do: gettext("stopped")
  defp time_chip(%{state: state}) when state in [:todo, :skipped], do: gettext("not run")
  defp time_chip(%{state: :kept}), do: gettext("not run again")
  defp time_chip(%{step_run: step_run}), do: Page.took(step_run) || gettext("not started")

  @doc """
  The Log tab: the step's lines, oldest first, as they arrive (`record.log`, a stream), each at
  its time in `record.zone`; a step that works shows its spinner row; a step nothing ran says why
  (`not_run` of `MishkaAutomationWeb.Run.Page.lane/1`), or that the run has not come to it yet.
  """
  attr(:part, :any, default: nil)
  attr(:record, :map, required: true)
  attr(:context, :map, default: %{})

  def log(assigns) do
    ~H"""
    <div data-testid="run-log">
      <p
        :if={is_nil(@record.step.step_run)}
        class="m-0 text-[12.5px] font-medium text-[#6f6d68]"
        data-testid="run-log-none"
      >
        {@record.step.not_run || gettext("Not reached yet. Its log starts when the run gets here.")}
      </p>
      <ol
        :if={@record.step.step_run}
        id="run-log-lines"
        phx-update="stream"
        class="m-0 flex list-none flex-col gap-1 p-0"
      >
        <li
          :for={{dom_id, line} <- @record.log}
          id={dom_id}
          class="mk-in flex items-start gap-2.5 rounded-[9px] px-2 py-1.5 text-[12.5px] hover:bg-[#faf9f6]"
          data-testid="run-log-line"
        >
          <span class={["text-[11px] text-[#9a978e]", Components.mono_font()]}>
            {Trace.clock(line.at, @record.zone)}
          </span>
          <span class={["mt-1.5 size-2 flex-none rounded-full", dot(kind(line))]} />
          <span class={["min-w-0 flex-1 font-medium", line_fg(line.kind, "text-[#17161a]")]}>
            {Errors.readable(line.message)}
          </span>
          <span class={[
            "flex-none text-right text-[11px] font-semibold",
            line_fg(line.kind, "text-[#9a978e]")
          ]}>
            {line_meta(line)}
          </span>
        </li>
      </ol>
      <div
        :if={@record.step.state == :run}
        class="mt-2 flex items-center gap-2 text-[12.5px] font-semibold text-[#4f4bcc]"
        data-testid="run-log-working"
      >
        <span class="size-3 animate-spin rounded-full border-2 border-[#dcdaf7] border-t-[#6d69e6]" />
        {gettext("working on \"{$step}\"", step: @record.step.name)}<span class="mk-caret">▍</span>
      </div>
      <p
        :if={@record.step.step_run && @record.step.state in [:wait, :stopped]}
        class="m-0 mt-2 text-[12.5px] font-semibold text-[#6f6d68]"
        data-testid="run-log-stands"
        data-state={@record.step.state}
      >
        {StepWords.long(@record.step.at) || gettext("Stopped")}
        <span :if={Costs.cut_call?(@record.step)} data-testid="run-log-cut-call">
          {cut_call_text()}
        </span>
      </p>
    </div>
    """
  end

  # The words of a failed line read rose and of a waiting line amber, as the dot does; any other
  # line keeps `plain`.
  defp line_fg(kind, _plain) when kind in ["step_failed", "run_failed"], do: "text-[#a23a52]"
  defp line_fg(kind, _plain) when kind in ["wait_opened", "step_waiting"], do: "text-[#8a5a00]"
  defp line_fg(_kind, plain), do: plain

  # A run that ended with a warning, or a step that did not go well, reads amber, not green.
  defp kind(%{kind: kind, meta: %{"warned" => true}}) when kind in ["run_finished", "step_done"],
    do: "run_warned"

  defp kind(%{kind: kind}), do: kind

  @doc "The colour of a line of a log or the journal, by its kind."
  @spec dot(String.t()) :: String.t()
  def dot(kind) when kind in ["step_done", "run_finished", "gate_closed"], do: "bg-[#1f9d6b]"
  def dot(kind) when kind in ["step_failed", "run_failed"], do: "bg-[#c8546d]"

  def dot(kind)
      when kind in [
             "step_retried",
             "step_late",
             "run_resumed",
             "run_cancelled",
             "run_warned",
             "server_stopped"
           ],
      do: "bg-[#e0a23a]"

  def dot(kind) when kind in ["wait_opened", "card_answered", "step_waiting"],
    do: "bg-[#8b6bd6]"

  def dot(kind) when kind in ["step_started", "gate_opened", "chunk_step"], do: "bg-[#6d69e6]"
  def dot(_kind), do: "bg-[#a8a5a0]"

  defp line_meta(%{meta: %{"attempt" => attempt}}) when is_integer(attempt) and attempt > 1,
    do: gettext("try {$n}", n: attempt)

  defp line_meta(%{meta: %{"visit" => visit}}) when is_integer(visit) and visit > 1,
    do: gettext("round {$n}", n: visit)

  defp line_meta(%{meta: %{"ms" => ms}}) when is_integer(ms), do: Page.ms(ms)
  defp line_meta(%{meta: %{"real" => false}}), do: gettext("recorded, not done")
  defp line_meta(_line), do: nil

  # The head of a finished sandbox run: what its steps really reached, when an author picked "Run
  # it for real" (`MishkaAutomationWeb.Run.Page.for_real/1`).
  defp sandbox_title([]), do: gettext("Sandbox run finished. Nothing left the site.")

  defp sandbox_title(for_real) do
    case Enum.any?(for_real, &match?({_step, :model}, &1)) do
      true -> gettext("Sandbox run finished. A model was really called, which may cost money.")
      false -> gettext("Sandbox run finished. A step of it ran for real.")
    end
  end

  defp sandbox_text([]),
    do:
      gettext(
        "Every outside action was only written down, so you can see what it would have done. A step not named here ran as in a real run."
      )

  defp sandbox_text(_for_real),
    do:
      gettext(
        "Each step set to run for real did. Every other outside action was only written down, so you can see what it would have done. A step not named here ran as in a real run."
      )

  defp for_real(step, :model),
    do:
      gettext("\"{$step}\" really called its model: {$cost}",
        step: step.name,
        cost: step |> Costs.of_step() |> Costs.cost_words()
      )

  defp for_real(step, :outside), do: gettext("\"{$step}\" ran for real", step: step.name)

  # A step the sandbox answered with the stand-in the run was given (`MishkaAutomation.Engine.Sandbox`).
  defp stand_in?(%{recorded: true, output: %{"stand_in" => true}}), do: true
  defp stand_in?(_step_run), do: false

  # A step the sandbox answered with the stand-in the run was given, or wrote down, with its type's
  # sample as its answer when it has one (`MishkaAutomation.Engine.Sandbox`).
  defp would(%{step_run: %{output: %{"stand_in" => true}, outcome: outcome}, name: name}),
    do: gettext("\"{$step}\" answered its stand-in: {$outcome}", step: name, outcome: outcome)

  defp would(%{step_run: %{output: %{"sample" => true}}, name: name}),
    do:
      gettext("\"{$step}\" would have run: recorded, not done. Its answer is a sample.",
        step: name
      )

  defp would(%{name: name}),
    do: gettext("\"{$step}\" would have run: recorded, not done", step: name)

  @doc "The Input and output tab: what the attempt received and what it handed on, cut when long."
  attr(:part, :any, default: nil)
  attr(:record, :map, required: true)
  attr(:context, :map, default: %{})

  def io(assigns) do
    step_run = assigns.record.step.step_run

    assigns =
      assigns
      |> assign(:input, step_run && step_run.input)
      |> assign(:output, step_run && output(step_run))
      |> assign(:all, Map.get(assigns.record, :all, false))

    ~H"""
    <div class="grid gap-3 md:grid-cols-2" data-testid="run-io">
      <.box
        title={gettext("What it received")}
        testid="run-io-input"
        all={@all}
        text={json(@input) || gettext("It has not received anything yet.")}
      />
      <.box
        title={gettext("What it handed on")}
        testid="run-io-output"
        all={@all}
        text={@output || gettext("Nothing yet.")}
      />
    </div>
    """
  end

  defp output(%{state: :failed}),
    do: gettext("Nothing. The step failed before it could hand anything on.")

  defp output(%{output: output}), do: json(output)

  attr(:title, :string, required: true)
  attr(:testid, :string, required: true)
  attr(:all, :boolean, default: false)
  attr(:text, :string, required: true)

  defp box(assigns) do
    long? = String.length(assigns.text) > @cut

    shown =
      if long? and not assigns.all,
        do: String.slice(assigns.text, 0, @cut) <> "…",
        else: assigns.text

    assigns = assign(assigns, long?: long?, shown: shown)

    ~H"""
    <div data-testid={@testid}>
      <div class="mb-1.5 text-[10.5px] font-bold text-[#6f6d68]">
        {@title}
      </div>
      <pre class={[
        Components.dark_block_class(),
        "m-0 max-h-[420px] overflow-auto whitespace-pre-wrap break-words rounded-xl p-3 text-[11.5px] leading-[1.55] text-[#e9e7f5]",
        Components.mono_font()
      ]}>{@shown}</pre>
      <button
        :if={@long? and not @all}
        type="button"
        phx-click="show_all"
        class="mt-1.5 cursor-pointer border-0 bg-transparent p-0 text-[11.5px] font-bold text-[#4f4bcc]"
        data-testid={@testid <> "-all"}
      >
        {gettext("show all")}
      </button>
    </div>
    """
  end

  @doc """
  A step's data as indented JSON, or nil for none. A value under a name that reads like a secret
  shows as `"[hidden]"` (`MishkaAutomation.Engine.Lines.received/1`).
  """
  @spec json(term()) :: String.t() | nil
  def json(nil), do: nil
  def json(value) when value == %{}, do: nil

  def json(value) do
    shown = Lines.received(value)

    case Jason.encode(shown, pretty: true) do
      {:ok, text} -> text
      {:error, _error} -> inspect(shown)
    end
  end

  @doc """
  The Config tab: the settings the step ran with, read from the version the run is pinned to (or
  the draft a sandbox run kept), never from a later edit, as a read-only list of names and values.
  A step whose type is installed names each setting with its Setup form's words
  (`MishkaAutomation.Builder.Typed.setup_keys/1`, a choice by its option's words) and leaves out
  the ones left empty, and what the form builds row by row (a card's evidence, a condition's rules)
  is one line per row; a step whose type is missing shows its settings by their own names. Who
  answers a card is said by name (`record.named`, `MishkaAutomation.People.by_id/2`), and a form as
  one line per field. Its tries and time limit follow.
  """
  attr(:part, :any, default: nil)
  attr(:record, :map, required: true)
  attr(:context, :map, default: %{})

  def config(assigns) do
    context = Map.put(assigns.context, :named, assigns.record.named)
    assigns = assign(assigns, :rows, config_rows(assigns.record.definition, context))

    ~H"""
    <div data-testid="run-config">
      <p class="m-0 mb-3 text-[12.5px] font-medium text-[#6f6d68]">{@record.config_note}</p>
      <p
        :if={@rows == []}
        class="m-0 text-[12.5px] font-medium text-[#6f6d68]"
        data-testid="run-config-none"
      >
        {gettext("This step has no settings.")}
      </p>
      <dl class="m-0 grid gap-x-6 gap-y-2 sm:grid-cols-2">
        <div
          :for={{name, value} <- @rows}
          class="flex min-w-0 flex-col gap-0.5 border-b border-[#f0efea] pb-2"
          data-testid="run-config-row"
        >
          <dt class="text-[11px] font-bold text-[#6f6d68]">{name}</dt>
          <dd class={["m-0 break-words text-[12.5px] text-[#17161a]", Components.mono_font()]}>
            <div :for={line <- List.wrap(value)}>{line}</div>
          </dd>
        </div>
      </dl>
    </div>
    """
  end

  defp config_rows(nil, _context), do: []

  defp config_rows(step, context) do
    settings =
      (step["settings"] || %{})
      |> Map.new(fn {name, value} -> {to_string(name), value} end)
      |> Lines.received()

    retry =
      case step["retry"] do
        %{"max_attempts" => n} -> [{gettext("Tries"), to_string(n)}]
        _none -> []
      end

    timeout =
      case step["timeout_seconds"] || step["timeout"] do
        nil -> []
        seconds -> [{gettext("Time limit"), gettext("{$n} s", n: seconds)}]
      end

    setting_rows(step["type"], settings, context) ++ retry ++ timeout
  end

  defp setting_rows(type, settings, context) when is_binary(type) do
    case Typed.setup_defaults(type, settings) do
      {:ok, %{settings_module: module} = defaults} when not is_nil(module) ->
        keys =
          defaults
          |> Map.merge(%{site_id: context[:site_id], actor: context[:actor]})
          |> Typed.setup_keys()

        for key <- keys ++ built_keys(defaults, keys),
            value = settings[to_string(key[:name])],
            value not in [nil, "", [], %{}] do
          {key[:label] || to_string(key[:name]), shown(value, key, context)}
        end

      _missing_or_none ->
        raw_rows(settings)
    end
  end

  defp setting_rows(_type, settings, _context), do: raw_rows(settings)

  # The settings a Setup form builds row by row (a card's evidence, a condition's rules) are none of
  # its keys, so the settings module names them, in the step type's words.
  defp built_keys(%{step_type: type, settings_module: module}, keys) do
    labels = if function_exported?(type, :labels, 0), do: type.labels(), else: %{}
    listed = MapSet.new(keys, &to_string(&1[:name]))

    for name <- module.keys(), to_string(name) not in listed do
      [name: name, label: labels[name] || Phoenix.Naming.humanize(name)]
    end
  end

  defp raw_rows(settings) do
    for {name, value} <- Enum.sort(settings), value not in [nil, "", [], %{}] do
      {name, plain(value)}
    end
  end

  defp shown([%{"label" => _label} | _more] = rows, _key, _context),
    do: for(row <- rows, do: Enum.join([row["label"], row["value"] || ""], ": "))

  defp shown([%{"path" => _path, "op" => _op} | _more] = rules, _key, _context),
    do: Enum.map(rules, &rule/1)

  defp shown([_one | _more] = asked, [{_key, _value} | _rest] = key, context) do
    case key[:name] in [:answered_by, "answered_by"] and Answerers.who(asked, context.named) do
      who when who in [false, ""] -> chosen(asked, key[:options])
      who -> who
    end
  end

  defp shown(%{"fields" => [_one | _more] = fields}, _key, _context) do
    for field <- fields do
      [field["label"] || field["name"], Field.type_words(field["type"]), needed(field)]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" · ")
    end
  end

  defp shown(value, key, _context), do: chosen(value, key[:options])

  # One line of a condition: `input.topic is equal to garden`.
  defp rule(rule) do
    op =
      Enum.find_value(Condition.operators(), rule["op"], fn {label, op} ->
        op == rule["op"] && Gettext.dgettext(MishkaCmsCore.Gettext, "mishka_gervaz", label)
      end)

    value = if Condition.valued?(rule["op"]), do: plain(rule["value"])
    [rule["path"], op, value] |> Enum.reject(&is_nil/1) |> Enum.join(" ")
  end

  defp needed(%{"required" => true}), do: gettext("needed")
  defp needed(_field), do: nil

  defp chosen(value, options) when is_list(options) do
    Enum.find_value(options, plain(value), fn
      {label, ^value} -> to_string(label)
      _other -> nil
    end)
  end

  defp chosen(value, _options), do: plain(value)

  defp plain(value) when is_binary(value), do: value
  defp plain(value) when is_number(value) or is_boolean(value), do: to_string(value)
  defp plain(value), do: Jason.encode!(value)

  @doc """
  The Cost tab (#266): what the step spent in the run, as four tiles, its model calls with their
  tokens, its tool calls, its attempts and its cost of the run's (`MishkaAutomationWeb.Run.Costs`),
  then the page's `:panel` parts of the area `cost` (the AI steps' calls), each given `record` with
  the step's `sums`. The page reads the sums on their own (`record.cost`), so the tab has its
  skeleton and "Try again".
  """
  attr(:part, :any, default: nil)
  attr(:record, :map, required: true)
  attr(:context, :map, default: %{})

  def cost(assigns) do
    ~H"""
    <Panel.panel
      :let={sums}
      async={@record.cost}
      key={:cost}
      rows={2}
      error={gettext("What this step cost could not be read.")}
    >
      <div class="grid grid-cols-2 gap-2.5 md:grid-cols-4" data-testid="run-cost">
        <div
          :for={tile <- Costs.tiles(sums, @record.step, @record.run)}
          class="rounded-xl border border-[#f0efea] bg-[#faf9f6] p-3"
          title={tile.title}
          data-testid={"run-cost-" <> tile.key}
        >
          <div class="text-[11px] font-bold text-[#6f6d68]">{tile.label}</div>
          <div class={["mt-0.5 text-[18px] font-semibold text-[#17161a]", Components.space_font()]}>
            {tile.value}
          </div>
          <div class="text-[11px] font-medium text-[#6f6d68]">{tile.note}</div>
        </div>
      </div>
      <PageParts.part
        :for={part <- @record.cost_panels}
        part={part}
        id={"run-cost-part-" <> part.key}
        record={Map.put(@record, :sums, sums)}
        context={@context}
      />
    </Panel.panel>
    """
  end

  ## What each step did

  @doc """
  "What each step did": one line per attempt, in the order they ran. Pressing a line pins the
  record to its step.
  """
  attr(:lane, :list, required: true)
  attr(:selected, :string, default: nil)

  def steps_table(assigns) do
    names = Map.new(assigns.lane, &{&1.id, &1})

    rows =
      assigns.lane
      |> Enum.flat_map(& &1.attempts)
      |> Enum.sort_by(& &1.inserted_at, DateTime)

    newest =
      assigns.lane |> Enum.map(& &1.step_run) |> Enum.reject(&is_nil/1) |> MapSet.new(& &1.id)

    assigns = assign(assigns, rows: rows, names: names, newest: newest)

    ~H"""
    <Components.card
      title={gettext("What each step did")}
      sub={
        gettext(
          "A new attempt is a new line, and so is a step that goes on after a wait. Nothing is overwritten. Press a row to see its record above."
        )
      }
      icon="list"
      body_class="pb-2"
      testid="run-steps"
    >
      <div class="mt-3 overflow-x-auto">
        <div class="min-w-[600px]">
          <Components.list_head cols={cols()}>
            <span>{gettext("Step")}</span>
            <span>{gettext("Kind")}</span>
            <span class="text-right">{gettext("Time")}</span>
            <span class="text-right">{gettext("Cost")}</span>
            <span>{gettext("Result")}</span>
          </Components.list_head>
          <p
            :if={@rows == []}
            class="m-0 px-5 py-4 text-[12.5px] font-medium text-[#6f6d68]"
            data-testid="run-steps-none"
          >
            {gettext("No step has run yet.")}
          </p>
          <Components.list_row
            :for={row <- @rows}
            id={"run-step-row-#{row.id}"}
            cols={cols()}
            phx-click="pick_step"
            phx-value-step={row.step_id}
            data-testid="run-step-row"
            class={row_bg(row, stands(row, @newest, @names), @selected)}
          >
            <span class="flex min-w-0 items-center gap-2">
              <span class={[
                "size-2 flex-none rounded-full",
                row_dot(row, stands(row, @newest, @names))
              ]} />
              <span class="truncate text-[12.5px] font-bold text-[#17161a]">
                {name(@names, row.step_id)}
              </span>
              <Components.chip :if={row.visit > 1} testid="run-step-round">
                {gettext("round {$n}", n: row.visit)}
              </Components.chip>
              <Components.chip :if={row.attempt > 1} testid="run-step-try">
                {gettext("try {$n}", n: row.attempt)}
              </Components.chip>
            </span>
            <span class="text-[12px] font-medium text-[#3a382f]">
              {kind_label(@names, row)}
            </span>
            <span class={["text-right text-[11.5px] text-[#3a382f]", Components.mono_font()]}>
              {Page.took(row) || "—"}
            </span>
            <span
              class={["text-right text-[11.5px] text-[#3a382f]", Components.mono_font()]}
              title={Costs.title(row)}
              data-testid="run-step-cost"
            >
              {row_cost(row)}
            </span>
            <span
              class={[
                "min-w-0 truncate text-[12px] font-semibold",
                result_tone(row, stands(row, @newest, @names))
              ]}
              data-testid="run-step-result"
              data-tone={answer_tone(row)}
              title={result(row, stands(row, @newest, @names))}
            >
              {result(row, stands(row, @newest, @names))}
            </span>
          </Components.list_row>
        </div>
      </div>
    </Components.card>
    """
  end

  defp cols, do: "grid-cols-[minmax(0,2fr)_110px_70px_70px_minmax(0,1.5fr)]"

  defp row_bg(%{step_id: id}, _stands, id), do: "bg-[#f6f5fd]"
  defp row_bg(%{state: :failed}, {:try, _next, _most}, _selected), do: nil
  defp row_bg(%{state: :failed}, _stands, _selected), do: "bg-[#fdf4f6]"
  defp row_bg(_row, _stands, _selected), do: nil

  # Where the step stands (`StepWords.at/2`), for the row it stands at: its newest one. nil for a
  # row the step went on from.
  defp stands(row, newest, names) do
    case MapSet.member?(newest, row.id) do
      true -> names[row.step_id].at
      false -> nil
    end
  end

  # What a try that ended cost; one that still works or waits, once it called a model.
  defp row_cost(%{state: state} = row) when state in [:succeeded, :failed], do: Costs.text(row)

  defp row_cost(row) do
    case {Decimal.gt?(row.cost, 0), row.unpriced_calls} do
      {false, 0} -> ""
      _spent -> Costs.text(row)
    end
  end

  defp kind_label(names, row), do: names |> kind(row) |> kind_words(row.type)

  # A step's kind in words, the same in the step record and in the table of steps; the steps that
  # shape a run's path (all of the kind `:branch`) say which one they are.
  defp kind_words(:branch, type), do: branch_label(type)
  defp kind_words(kind, _type), do: Design.step_kind(kind).label

  defp branch_label("fan_out"), do: gettext("Together")
  defp branch_label("for_each"), do: gettext("For each")
  defp branch_label("join"), do: gettext("Join")
  defp branch_label("condition"), do: gettext("Choose a path")

  defp branch_label(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        Gettext.gettext(MishkaCmsCore.Gettext, Plugins.values(module).label)

      :error ->
        Design.step_kind(:branch).label
    end
  end

  defp kind(names, row) do
    case names[row.step_id] do
      %{kind: kind} -> kind
      _gone -> Library.kind(row.type) || :auto
    end
  end

  defp name(names, id) do
    case names[id] do
      %{name: name} -> name
      _gone -> id
    end
  end

  # A person's step that is done takes its answer's tone (`Page.answer/1`), as its lane pill does.
  defp answer_tone(row) do
    case Page.answer(row) do
      %{tone: tone} -> tone
      nil -> nil
    end
  end

  defp row_dot(%{state: state}, nil) when state in [:waiting, :running], do: "bg-[#a8a5a0]"

  defp row_dot(row, stands) do
    case answer_tone(row) do
      nil -> state_dot(row, StepWords.state(stands || row.state))
      tone -> Design.tone(tone).dot
    end
  end

  # A run stopped at a try that failed: the try still did.
  defp state_dot(%{state: :failed}, :stopped), do: state_dot(:fail)
  defp state_dot(_row, state), do: state_dot(state)

  defp state_dot(:done), do: "bg-[#1f9d6b]"
  defp state_dot(:kept), do: "bg-[#9fd3b8]"
  defp state_dot(:run), do: "bg-[#6d69e6] mk-pulse-i"
  defp state_dot(:wait), do: "bg-[#e0a23a] mk-pulse-a"
  defp state_dot(:fail), do: "bg-[#c8546d]"
  defp state_dot(_state), do: "bg-[#a8a5a0]"

  defp result_tone(%{state: :failed}, {:try, _next, _most}), do: "text-[#8a5a00]"
  defp result_tone(%{state: :failed}, _stands), do: "text-[#a23a52]"

  defp result_tone(row, _stands) do
    case answer_tone(row) do
      nil -> "text-[#3a382f]"
      tone -> Design.tone(tone).fg
    end
  end

  defp result(%{state: :succeeded, held: held, let_on?: true}, _stands) when is_binary(held),
    do: gettext("Went on, its checks still open: {$found}", found: held)

  defp result(%{state: :succeeded, held: held}, _stands) when is_binary(held),
    do: gettext("Held by its checks: {$found}", found: held)

  # A person's answer comes first, so a sandbox approval reads "Approved (sandbox)".
  defp result(%{state: :succeeded} = row, _stands) do
    case {Page.answer(row), Map.get(row, :recorded) == true} do
      {%{label: label}, true} -> gettext("{$answer} (sandbox)", answer: label)
      {%{label: label}, false} -> label
      {nil, true} -> gettext("Recorded, not done")
      {nil, false} -> gettext("Handed on its result")
    end
  end

  defp result(%{state: :kept}, _stands), do: gettext("Kept from the run before")
  defp result(gate, :branches), do: Page.gate_counts(gate)

  # A step that wakes goes on in a step run of its own (ADR 0043), so the one that waited keeps
  # `waiting` as its last state and says where its result is.
  defp result(%{state: state}, nil) when state in [:waiting, :running],
    do: gettext("Waited, went on below")

  defp result(%{state: :failed} = row, {:try, _next, _most} = stands),
    do: "#{StepWords.long(stands)}: #{error(row)}"

  defp result(%{state: :failed} = row, _stands), do: error(row)
  defp result(%{state: :skipped}, _stands), do: gettext("Skipped")
  defp result(_row, stands), do: StepWords.long(stands || :cancelled)

  defp error(%{error: error}) when is_binary(error), do: Errors.readable(error)
  defp error(_row), do: gettext("Failed")

  ## The right column

  @doc """
  The facts of the run (#57, section 4): each `%{key, label, value}`, with `navigate`, a page, or
  `press`, an event of the page, when its value is a link, then a plugin's, "Budget for
  this run" as a bar, what `run` cost against the budget that stops it first (`budget`, the page's
  read of `MishkaAutomation.Spend.Page.run_budget/2`), and the links to where its rules live.
  """
  attr(:facts, :list, required: true)
  attr(:run, :map, required: true)
  attr(:budget, :any, required: true, doc: "the `Phoenix.LiveView.AsyncResult` of its budget")
  attr(:links, :list, default: [])
  slot(:inner_block)

  def facts(assigns) do
    ~H"""
    <Components.card title={gettext("Facts")} icon="info" testid="run-facts">
      <dl class="m-0 flex flex-col">
        <div
          :for={fact <- @facts}
          class="flex items-baseline justify-between gap-3 border-b border-[#f0efea] py-2 last:border-0"
          data-testid={"run-fact-" <> fact.key}
        >
          <dt class="text-[12px] font-semibold text-[#6f6d68]">{fact.label}</dt>
          <dd class="m-0 min-w-0 truncate text-right text-[12.5px] font-bold text-[#17161a]">
            <.link :if={fact[:navigate]} navigate={fact.navigate} class="text-[#4f4bcc] no-underline">
              {fact.value}
            </.link>
            <button
              :if={fact[:press]}
              type="button"
              phx-click={fact.press}
              class="cursor-pointer border-0 bg-transparent p-0 font-bold text-[#4f4bcc]"
              data-testid={"run-fact-press-" <> fact.key}
            >
              {fact.value}
            </button>
            <span :if={!fact[:navigate] && !fact[:press]}>{fact.value}</span>
          </dd>
        </div>
      </dl>
      {render_slot(@inner_block)}
      <div class="mt-3" data-testid="run-budget">
        <div class="text-[11px] font-bold text-[#6f6d68]">{gettext("Budget for this run")}</div>
        <Panel.panel
          :let={budget}
          async={@budget}
          key={:budget}
          rows={1}
          error={gettext("The budget of this run could not be read.")}
        >
          <.budget_bar bar={Costs.bar(@run, budget)} />
        </Panel.panel>
      </div>
      <div
        :if={@links != []}
        class="mt-3 flex flex-wrap gap-3.5 border-t border-[#f0efea] pt-3"
        data-testid="run-fact-links"
      >
        <.link
          :for={link <- @links}
          navigate={link.navigate}
          class="text-[12px] font-bold text-[#4f4bcc] no-underline"
          data-testid={"run-fact-link-" <> link.key}
        >
          {link.label}
        </.link>
      </div>
    </Components.card>
    """
  end

  attr(:bar, :map, required: true)

  defp budget_bar(assigns) do
    ~H"""
    <div class="mt-1.5 h-2 overflow-hidden rounded bg-[#f0efea]">
      <div class="h-2 rounded bg-[#5b57d6]" style={"width: #{@bar.pct}%"} />
    </div>
    <div class={[
      "mt-1.5 flex justify-between text-[11px] text-[#6f6d68]",
      Components.mono_font()
    ]}>
      <span title={@bar.title} data-testid="run-budget-spent">
        {@bar.spent}
      </span>
      <span title={@bar.named} data-testid="run-budget-limit">{@bar.limit}</span>
    </div>
    """
  end

  @doc """
  The journal (#57, section 5): a dark box with the run's last lines, each with its time in
  `zone` (named once in its head), coloured by its kind, a caret while the run moves, and Copy.
  """
  attr(:lines, :list, required: true)
  attr(:zone, :string, required: true)
  attr(:moving, :boolean, default: false)
  attr(:copy, :any, required: true, doc: "the JS of the Copy button")

  def journal(assigns) do
    ~H"""
    <section
      class={[
        Components.dark_block_class(),
        "rounded-2xl p-4 text-[#e9e7f5] shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      ]}
      data-testid="run-journal"
    >
      <div class="mb-3 flex items-center gap-2">
        <span class={["text-[12px] font-bold text-[#a9a6c9]", Components.mono_font()]}>&gt;_</span>
        <h2 class={["m-0 flex-1 text-[14px] font-semibold", Components.space_font()]}>
          {gettext("Journal")}
        </h2>
        <span class="text-[11px] font-medium text-[#a9a6c9]" data-testid="run-journal-zone">
          {gettext("Times in {$zone}", zone: @zone)}
        </span>
        <button
          type="button"
          phx-click={@copy}
          class="cursor-pointer rounded-lg border border-[#3a3946] bg-transparent px-2.5 py-1 text-[11px] font-bold text-[#e9e7f5]"
          data-testid="run-journal-copy"
        >
          {gettext("Copy")}
        </button>
      </div>
      <p :if={@lines == []} class="m-0 text-[12px] text-[#a9a6c9]">{gettext("Nothing yet.")}</p>
      <ol class={["m-0 flex list-none flex-col gap-1.5 p-0 text-[11.5px]", Components.mono_font()]}>
        <li :for={line <- @lines} class="mk-in leading-[1.5]" data-testid="run-journal-line">
          <span class="text-[#7d7a95]">{Trace.clock(line.at, @zone)}</span>
          <span class={journal_tone(kind(line))}>{Errors.readable(line.message)}</span>
        </li>
      </ol>
      <span :if={@moving} class="mk-caret mt-1 inline-block text-[#a9a6c9]">▍</span>
    </section>
    """
  end

  defp journal_tone(kind)
       when kind in [
              "step_failed",
              "step_late",
              "run_failed",
              "step_retried",
              "run_resumed",
              "run_warned",
              "server_stopped",
              "log_warn",
              "log_error",
              "check_warn"
            ],
       do: "text-[#f2c27a]"

  defp journal_tone(kind) when kind in ["step_done", "run_finished", "gate_closed"],
    do: "text-[#8fd9b4]"

  defp journal_tone(kind) when kind in ["wait_opened", "card_answered"], do: "text-[#c4b2f2]"
  defp journal_tone("step_waiting"), do: "text-[#7d7a95]"
  defp journal_tone(_kind), do: "text-[#e9e7f5]"

  @doc """
  The journal's lines as plain text, for Copy, each at its time in `zone`; a raw engine error
  reads as `MishkaAutomation.Engine.Errors.readable/1`'s sentence, as on the page.
  """
  @spec journal_text([map()], String.t()) :: String.t()
  def journal_text(lines, zone),
    do: Enum.map_join(lines, "\n", &"#{Trace.clock(&1.at, zone)} #{Errors.readable(&1.message)}")
end
