# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.Parts do
  @moduledoc """
  How One run's page (#57) draws, as function components the page and its tabs share:

    * `lane/1`, the step lane: a round stop per step, its state pill and meta line under it, eight
      states (#57's table: Done, Kept from before, Running, Waiting, Failed, Stopped here,
      Skipped, Not reached). `MishkaAutomationWeb.Components.lane/1` draws five; this one is
      the page's until the core has a stepper (`# core:` in the handoff);
    * `step_pill/1`, a step's state pill;
    * `record_head/1`, the head of the step record;
    * `log/1`, `io/1` and `config/1`, the record's tabs (`MishkaAutomation.Plugins.RunPage`
      registers them as `automation.run` `:tab` parts);
    * `steps_table/1`, "What each step did", one line per attempt;
    * `facts/1` and `journal/1`, the right column.

  Every word goes through gettext; every control has a `data-testid`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomationWeb.Builder.Library
  alias MishkaAutomationWeb.{Components, Design}
  alias MishkaAutomationWeb.Run.Page

  @cut 1200

  ## The lane

  @doc "The words and tone of a step's state."
  @spec step_state(atom()) :: %{label: String.t(), tone: atom()}
  def step_state(:done), do: %{label: gettext("Done"), tone: :ok}
  def step_state(:kept), do: %{label: gettext("Kept from before"), tone: :mute}
  def step_state(:run), do: %{label: gettext("Running"), tone: :info}
  def step_state(:wait), do: %{label: gettext("Waiting"), tone: :warn}
  def step_state(:fail), do: %{label: gettext("Failed"), tone: :bad}
  def step_state(:stopped), do: %{label: gettext("Stopped here"), tone: :mute}
  def step_state(:skipped), do: %{label: gettext("Skipped"), tone: :mute}
  def step_state(_todo), do: %{label: gettext("Not reached"), tone: :mute}

  @doc "The pill of a step's state."
  attr(:state, :atom, required: true)
  attr(:testid, :string, default: nil)

  def step_pill(assigns) do
    assigns = assign(assigns, :entry, step_state(assigns.state))
    assigns = assign(assigns, :t, Design.tone(assigns.entry.tone))

    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
        @t.bg,
        @t.fg
      ]}
      data-testid={@testid}
      data-state={@state}
    >
      <span class={[
        "h-1.5 w-1.5 flex-none rounded-full",
        @t.dot,
        @state == :run && "mk-pulse-i",
        @state == :wait && "mk-pulse-a"
      ]}></span>
      {@entry.label}
    </span>
    """
  end

  @doc """
  The step lane: one round stop per step, left to right (top to bottom on a phone), its name, its
  state pill and its meta line under it. The step whose record is open has a ring; a press on a
  stop sends `event` with `phx-value-step`.
  """
  attr(:steps, :list, required: true)
  attr(:selected, :string, default: nil)
  attr(:event, :string, default: "pick_step")

  def lane(assigns) do
    ~H"""
    <ol
      class="m-0 flex list-none flex-col gap-3 p-0 sm:flex-row sm:items-start sm:gap-0 sm:overflow-x-auto"
      data-testid="run-lane"
    >
      <li
        :for={{step, index} <- Enum.with_index(@steps)}
        class="flex min-w-0 items-center gap-3 sm:min-w-[110px] sm:flex-[1_1_0] sm:flex-col sm:gap-0 sm:text-center"
        data-testid={"run-lane-step-#{step.id}"}
        data-state={step.state}
      >
        <div class="flex items-center sm:w-full">
          <span class={[
            "hidden h-[3px] flex-1 sm:block",
            index == 0 && "bg-transparent",
            index > 0 && line(step.state)
          ]} />
          <button
            type="button"
            phx-click={@event}
            phx-value-step={step.id}
            aria-pressed={to_string(step.id == @selected)}
            aria-label={gettext("Show the record of this step")}
            title={step.name}
            data-testid={"run-lane-pick-#{step.id}"}
            class={[
              "relative flex size-11 flex-none cursor-pointer items-center justify-center rounded-full border-2 p-0",
              stop(step.state),
              step.id == @selected && "ring-2 ring-[#6d69e6] ring-offset-2",
              step.state == :wait && "mk-pulse-a"
            ]}
          >
            <Components.glyph name={icon(step.state)} size={18} />
            <span
              :if={step.state == :run}
              class="absolute -inset-[5px] animate-spin rounded-full border-2 border-transparent border-t-[#6d69e6]"
            />
          </button>
          <span class={[
            "hidden h-[3px] flex-1 sm:block",
            index == length(@steps) - 1 && "bg-transparent",
            index < length(@steps) - 1 && line(Enum.at(@steps, index + 1).state),
            index < length(@steps) - 1 && Enum.at(@steps, index + 1).state == :run && "mk-stripes"
          ]} />
        </div>
        <div class="min-w-0 sm:mt-2 sm:px-1">
          <div class="truncate text-[12px] font-bold text-[#17161a]">{step.name}</div>
          <div class="mt-1"><.step_pill state={step.state} /></div>
          <div
            :if={step.meta}
            class="mt-1 text-[11px] font-semibold text-[#6f6d68]"
            data-testid={"run-lane-meta-#{step.id}"}
          >
            {step.meta}
          </div>
        </div>
      </li>
    </ol>
    """
  end

  defp line(state) when state in [:done, :kept, :run, :wait, :fail, :stopped],
    do: "bg-[#1f9d6b]"

  defp line(_state), do: "bg-[#e4e2dc]"

  defp stop(:done), do: "border-[#1f9d6b] bg-[#e9f6ef] text-[#1f7a55]"
  defp stop(:kept), do: "border-[#bfe3cf] bg-[#f3faf6] text-[#5c8f75]"
  defp stop(:run), do: "border-[#6d69e6] bg-[#f2f1fc] text-[#4f4bcc]"
  defp stop(:wait), do: "border-[#e0a23a] bg-[#fdf3dc] text-[#8a5a00]"
  defp stop(:fail), do: "border-[#c8546d] bg-[#fbeef1] text-[#a23a52]"
  defp stop(:stopped), do: "border-[#a8a5a0] bg-[#f2f1ec] text-[#5c5a54]"
  defp stop(:skipped), do: "border-dashed border-[#d6d3cb] bg-[#faf9f6] text-[#b2afa8]"
  defp stop(_todo), do: "border-[#e4e2dc] bg-white text-[#9a978e]"

  defp icon(:done), do: "check"
  defp icon(:kept), do: "check"
  defp icon(:run), do: "play"
  defp icon(:wait), do: "user"
  defp icon(:fail), do: "warn"
  defp icon(:stopped), do: "pause"
  defp icon(:skipped), do: "x"
  defp icon(_todo), do: "clock"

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

  def panel(assigns) do
    run = assigns.run
    at = Enum.find(assigns.lane, &(&1.id == run.current_step_id))

    assigns =
      assign(assigns,
        kind: Page.panel(run),
        at: at,
        at_name: (at && at.name) || run.current_step_name || "",
        card: Page.card(run),
        timer: Page.timer(run),
        made: Page.made(run)
      )

    ~H"""
    <div data-testid="run-panel" data-panel={@kind}>
      <.panel_box :if={@kind == :running} tone={:info} icon="play">
        <:title>
          {gettext("Step %{n} of %{total}: %{step}",
            n: min(@run.steps_done + 1, max(@run.steps_total, 1)),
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
        <div class="mt-3 text-[12px] font-semibold">
          {gettext("Elapsed")}
          <span
            class={["ml-1 font-bold text-[#17161a]", Components.mono_font()]}
            data-testid="run-elapsed"
          >
            {MishkaAutomationWeb.Run.Words.duration(@run)}
          </span>
        </div>
      </.panel_box>

      <.panel_box :if={@kind == :waiting} tone={:warn} icon="user">
        <:title>{gettext("Waiting for a person: %{step}", step: lower_first(@at_name))}</:title>
        <div :if={@card} class="mt-1" data-testid="run-card">
          <div class="text-[13px] font-bold text-[#17161a]">{card_title(@card)}</div>
          <div :if={why(@card)} class="mt-0.5 text-[12px] font-medium">{why(@card)}</div>
          <div :if={@card.until} class="mt-1 text-[12px] font-semibold">
            <MishkaCmsCoreWeb.Live.Admin.LivePage.countdown
              id={"run-card-left-" <> @card.id}
              at={@card.until}
              done={gettext("its time is up")}
            /> {gettext("left")}
          </div>
        </div>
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
            data-testid="run-reject"
          >
            {gettext("Reject")}
          </Components.action_button>
          <Components.action_button
            :if={@answer.may? and @answer.approval?}
            variant={:primary}
            icon="check"
            phx-click="approve"
            data-testid="run-approve"
          >
            {approve_label(@card)}
          </Components.action_button>
        </:actions>
      </.panel_box>

      <.panel_box :if={@kind == :timer} tone={:info} icon="clock">
        <:title>{gettext("Waits until its time: %{step}", step: lower_first(@at_name))}</:title>
        <div class="mt-1 text-[12px] font-semibold" data-testid="run-timer">
          {gettext("It goes on by itself in")}
          <MishkaCmsCoreWeb.Live.Admin.LivePage.countdown
            id={"run-timer-left-" <> @timer.id}
            at={@timer.until}
            done={gettext("a moment")}
          />. {gettext("No job runs while it waits.")}
        </div>
      </.panel_box>

      <.panel_box :if={@kind == :failed} tone={:bad} icon="warn">
        <:title>{gettext("Failed at \"%{step}\"", step: @at_name)}</:title>
        <p class="m-0 mt-1 text-[12.5px] font-medium">
          {gettext("%{error}. The steps before it are kept, so a new run can start from here.",
            error: String.trim_trailing(@run.error || gettext("It stopped"), ".")
          )}
        </p>
        <pre
          :if={@at && @at.step_run && @at.step_run.error}
          class={[
            "m-0 mt-3 max-h-[220px] overflow-auto whitespace-pre-wrap rounded-xl bg-[#1d1c22] p-3 text-[11.5px] text-[#f2c9d2]",
            Components.mono_font()
          ]}
          data-testid="run-error-detail"
        >{@at.step_run.error}</pre>
        <:actions>
          <Components.action_button
            :if={@may.edit and @at != nil and MishkaAutomation.Application.builder?()}
            icon="edit"
            navigate={
              MishkaAutomationWeb.Routes.builder_path(@run.workflow_id,
                step: @at.id,
                group: @at.group
              )
            }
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

      <.panel_box :if={@kind == :finished} tone={:ok} icon="check">
        <:title>{finished_title(@run)}</:title>
        <p class="m-0 mt-1 text-[12.5px] font-medium" data-testid="run-finished-text">
          {finished_text(@run)}
        </p>
        <.made_list made={@made} />
      </.panel_box>

      <.panel_box :if={@kind == :sandbox} tone={:blue} icon="shield">
        <:title>{gettext("Sandbox run finished. Nothing left the site.")}</:title>
        <p class="m-0 mt-1 text-[12.5px] font-medium">
          {gettext(
            "Every read was real. Every outside action was only written down, so you can see what it would have done."
          )}
        </p>
        <ul class="m-0 mt-3 flex list-none flex-col gap-1.5 p-0" data-testid="run-would">
          <li
            :for={step <- @lane}
            :if={step.step_run && step.step_run.recorded}
            class="text-[12.5px] font-semibold"
          >
            ✓ {gettext("\"%{step}\" would have run: recorded, not done", step: step.name)}
          </li>
          <li :for={line <- @made} class="text-[12.5px] font-semibold">✓ {line.text}</li>
        </ul>
      </.panel_box>

      <.panel_box :if={@kind == :stopped} tone={:mute} icon="pause">
        <:title>{gettext("Stopped at \"%{step}\"", step: @at_name)}</:title>
        <p class="m-0 mt-1 text-[12.5px] font-medium" data-testid="run-stopped-text">
          {gettext("%{reason} %{ago}. What ran before is kept, and nothing after it happened.",
            reason: stopped_why(@run, @user),
            ago: Page.ago(@run.finished_at)
          )}
          <span :if={@run.error}>{gettext("Why: %{reason}", reason: @run.error)}</span>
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
        <div :if={@actions != []} class="flex flex-wrap gap-2">{render_slot(@actions)}</div>
      </div>
    </div>
    """
  end

  attr(:made, :list, required: true)

  defp made_list(assigns) do
    ~H"""
    <ul class="m-0 mt-3 flex list-none flex-col gap-1.5 p-0" data-testid="run-made">
      <li :if={@made == []} class="text-[12.5px] font-semibold">
        ✓ {gettext("The last step handed on its result")}
      </li>
      <li :for={line <- @made} class="text-[12.5px] font-semibold">
        ✓ {line.text}
        <span :if={line.detail} class="ml-1 font-medium text-[#6f6d68]">{line.detail}</span>
      </li>
    </ul>
    """
  end

  defp finished_title(%{newer_count: count}) when is_integer(count) and count > 0,
    do:
      ngettext(
        "Finished well. %{count} newer run started since.",
        "Finished well. %{count} newer runs started since.",
        count
      )

  defp finished_title(%{finished_at: at}),
    do: gettext("Finished well %{ago}", ago: Page.ago(at))

  defp finished_text(run) do
    asked =
      case Page.asked?(run) do
        true -> gettext("A person approved one step.")
        false -> gettext("Nobody had to be asked.")
      end

    gettext("It took %{took}. %{asked}", took: Page.took_all(run), asked: asked)
  end

  @doc "Why a stopped run stopped, as the panel says it."
  @spec stopped_why(map(), map()) :: String.t()
  def stopped_why(%{stopped_by_id: id}, %{id: id}) when is_binary(id),
    do: gettext("You stopped it")

  def stopped_why(%{stopped_by: %{email: email}}, _user) when not is_nil(email),
    do: gettext("Stopped by %{name}", name: to_string(email))

  def stopped_why(_run, _user), do: gettext("It was stopped")

  defp approve_label(%{card_class: "pub"}), do: gettext("Approve and publish")
  defp approve_label(_card), do: gettext("Approve")

  defp why(%{decision: %{"why" => why}}) when is_binary(why) and why != "", do: why
  defp why(_card), do: nil

  defp card_title(%{title: title}) when is_binary(title) and title != "", do: title
  defp card_title(%{decision: %{"title" => title}}) when is_binary(title), do: title
  defp card_title(%{decision: %{"prompt" => prompt}}) when is_binary(prompt), do: prompt
  defp card_title(_card), do: gettext("A decision waits")

  defp lower_first(<<first::utf8, rest::binary>>), do: String.downcase(<<first::utf8>>) <> rest
  defp lower_first(text), do: text

  ## The step record

  @doc "The head of the step record (#57, section 2)."
  attr(:step, :map, required: true)
  attr(:total, :integer, required: true)
  attr(:picked, :boolean, default: false)
  attr(:builder, :string, default: nil, doc: "the builder's address on this step")

  def record_head(assigns) do
    assigns = assign(assigns, :kind, Library.kind(assigns.step.type) || :auto)

    ~H"""
    <div class="flex flex-wrap items-start gap-3" data-testid="run-record-head">
      <Components.kind_tile kind={@kind} size={38} />
      <div class="min-w-0 flex-[1_1_240px]">
        <div class="text-[11px] font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
          {gettext("Step %{n} of %{total}", n: @step.number, total: @total)}
          <span :if={!@picked}>· {gettext("follows the run")}</span>
          <span :if={@picked}>· {gettext("you picked this step")}</span>
        </div>
        <div class={["text-[17px] font-semibold text-[#17161a]", Components.space_font()]}>
          {@step.name}
        </div>
        <div class={["text-[11.5px]", Components.mono_font()]}>
          <MishkaAutomationWeb.StepType.Parts.type_link key={@step.type} testid="run-record-type" />
        </div>
      </div>
      <div class="flex flex-wrap items-center gap-2">
        <.step_pill state={@step.state} testid="run-record-state" />
        <Components.chip testid="run-record-time">{time_chip(@step)}</Components.chip>
        <Components.chip :if={@step.step_run && @step.step_run.recorded} testid="run-record-recorded">
          {gettext("recorded, not done")}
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
          navigate={@builder}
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
  The Log tab: the step's lines, oldest first, as they arrive (`record.log`, a stream); a step
  that works shows its spinner row; a step not reached says so.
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
        {gettext("Not reached yet. Its log starts when the run gets here.")}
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
            {Calendar.strftime(line.at, "%H:%M:%S")}
          </span>
          <span class={["mt-1.5 size-2 flex-none rounded-full", dot(line.kind)]} />
          <span class="min-w-0 flex-1 font-medium text-[#17161a]">{line.message}</span>
          <span class="text-[11px] font-semibold text-[#9a978e]">{line_meta(line)}</span>
        </li>
      </ol>
      <div
        :if={@record.step.state == :run}
        class="mt-2 flex items-center gap-2 text-[12.5px] font-semibold text-[#4f4bcc]"
        data-testid="run-log-working"
      >
        <span class="size-3 animate-spin rounded-full border-2 border-[#dcdaf7] border-t-[#6d69e6]" />
        {gettext("working on \"%{step}\"", step: @record.step.name)}<span class="mk-caret">▍</span>
      </div>
    </div>
    """
  end

  @doc "The colour of a line of a log or the journal, by its kind."
  @spec dot(String.t()) :: String.t()
  def dot(kind) when kind in ["step_done", "run_finished", "gate_closed"], do: "bg-[#1f9d6b]"
  def dot(kind) when kind in ["step_failed", "run_failed"], do: "bg-[#c8546d]"

  def dot(kind) when kind in ["step_retried", "run_resumed", "run_cancelled"],
    do: "bg-[#e0a23a]"

  def dot(kind) when kind in ["wait_opened", "step_waiting"], do: "bg-[#8b6bd6]"
  def dot(kind) when kind in ["step_started", "gate_opened", "chunk_step"], do: "bg-[#6d69e6]"
  def dot(_kind), do: "bg-[#a8a5a0]"

  defp line_meta(%{meta: %{"attempt" => attempt}}) when is_integer(attempt) and attempt > 1,
    do: gettext("round %{n}", n: attempt)

  defp line_meta(%{meta: %{"ms" => ms}}) when is_integer(ms), do: Page.ms(ms)
  defp line_meta(%{meta: %{"real" => false}}), do: gettext("recorded, not done")
  defp line_meta(_line), do: nil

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
      <div class="mb-1.5 text-[11px] font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
        {@title}
      </div>
      <pre class={[
        "m-0 max-h-[420px] overflow-auto whitespace-pre-wrap break-words rounded-xl bg-[#1d1c22] p-3 text-[11.5px] leading-[1.55] text-[#e9e7f5]",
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

  @doc "A value as indented JSON, or nil for none."
  @spec json(term()) :: String.t() | nil
  def json(nil), do: nil
  def json(value) when value == %{}, do: nil

  def json(value) do
    case Jason.encode(value, pretty: true) do
      {:ok, text} -> text
      {:error, _error} -> inspect(value)
    end
  end

  @doc """
  The Config tab: the settings the step ran with, read from the version the run is pinned to (or
  the draft a sandbox run kept), never from a later edit. A step whose type is installed shows them
  in the type's own Setup form, the builder's (`MishkaAutomation.Builder.Typed.setup_defaults/2`),
  inside a disabled `fieldset`, so every field reads as the builder draws it and none can change;
  its tries and time limit follow as rows. A step whose type is missing, or has no settings, shows
  its settings as names and values.
  """
  attr(:part, :any, default: nil)
  attr(:record, :map, required: true)
  attr(:context, :map, default: %{})

  def config(assigns) do
    step = assigns.record.definition
    setup = config_setup(step, assigns.context)

    assigns =
      assigns
      |> assign(:setup, setup)
      |> assign(:form_id, "run-config-form-" <> ((step && step["id"]) || "none"))
      |> assign(:rows, config_rows(step, setup))

    ~H"""
    <div data-testid="run-config">
      <p class="m-0 mb-3 text-[12.5px] font-medium text-[#6f6d68]">{@record.config_note}</p>
      <fieldset
        :if={@setup}
        disabled
        class="m-0 mb-3 min-w-0 border-0 p-0"
        data-testid="run-config-form"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={@setup.form}
          current_user={@context[:actor]}
          submit={:external}
          defaults={@setup}
        />
      </fieldset>
      <dl class="m-0 grid gap-x-6 gap-y-2 sm:grid-cols-2">
        <div
          :for={{name, value} <- @rows}
          class="flex min-w-0 flex-col gap-0.5 border-b border-[#f0efea] pb-2"
        >
          <dt class="text-[11px] font-bold text-[#6f6d68]">{name}</dt>
          <dd class={["m-0 break-words text-[12.5px] text-[#17161a]", Components.mono_font()]}>
            {value}
          </dd>
        </div>
      </dl>
    </div>
    """
  end

  defp config_setup(%{"type" => type} = step, context) when is_binary(type) do
    case Typed.setup_defaults(type, step["settings"] || %{}) do
      {:ok, %{settings_module: module} = defaults} when not is_nil(module) ->
        Map.merge(defaults, %{site_id: context[:site_id], actor: context[:actor]})

      _missing_or_none ->
        nil
    end
  end

  defp config_setup(_step, _context), do: nil

  defp config_rows(nil, _setup), do: []

  defp config_rows(step, setup) do
    settings =
      for {name, value} <- step["settings"] || %{},
          is_nil(setup),
          value not in [nil, "", [], %{}] do
        {name, plain(value)}
      end

    retry =
      case step["retry"] do
        %{"max_attempts" => n} -> [{gettext("Tries"), to_string(n)}]
        _none -> []
      end

    timeout =
      case step["timeout_seconds"] || step["timeout"] do
        nil -> []
        seconds -> [{gettext("Time limit"), gettext("%{n} s", n: seconds)}]
      end

    Enum.sort(settings) ++ retry ++ timeout
  end

  defp plain(value) when is_binary(value), do: value
  defp plain(value) when is_number(value) or is_boolean(value), do: to_string(value)
  defp plain(value), do: Jason.encode!(value)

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
          "A new attempt is a new line. Nothing is overwritten. Press a row to see its record above."
        )
      }
      icon="list"
      body_class="pb-2"
      testid="run-steps"
    >
      <div class="mt-3 overflow-x-auto">
        <div class="min-w-[560px]">
          <Components.list_head cols={cols()}>
            <span>{gettext("Step")}</span>
            <span>{gettext("Kind")}</span>
            <span>{gettext("Time")}</span>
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
            class={row.step_id == @selected && "bg-[#f6f5fd]"}
          >
            <span class="flex min-w-0 items-center gap-2">
              <span class={["size-2 flex-none rounded-full", row_dot(row.state)]} />
              <span class="truncate text-[12.5px] font-bold text-[#17161a]">
                {name(@names, row.step_id)}
              </span>
              <Components.chip :if={row.attempt > 1}>
                {gettext("round %{n}", n: row.attempt)}
              </Components.chip>
            </span>
            <span class="text-[12px] font-medium text-[#3a382f]">
              {Design.step_kind(Library.kind(row.type) || :auto).label}
            </span>
            <span class="text-[12px] font-medium text-[#3a382f]">{Page.took(row) || "—"}</span>
            <span class={["min-w-0 truncate text-[12px] font-semibold", result_tone(row.state)]}>
              {result(row, MapSet.member?(@newest, row.id))}
            </span>
          </Components.list_row>
        </div>
      </div>
    </Components.card>
    """
  end

  defp cols, do: "grid-cols-[minmax(0,2fr)_minmax(0,1fr)_80px_minmax(0,2fr)]"

  defp name(names, id) do
    case names[id] do
      %{name: name} -> name
      _gone -> id
    end
  end

  defp row_dot(:succeeded), do: "bg-[#1f9d6b]"
  defp row_dot(:kept), do: "bg-[#9fd3b8]"
  defp row_dot(:running), do: "bg-[#6d69e6] mk-pulse-i"
  defp row_dot(:waiting), do: "bg-[#e0a23a] mk-pulse-a"
  defp row_dot(:failed), do: "bg-[#c8546d]"
  defp row_dot(_state), do: "bg-[#a8a5a0]"

  defp result_tone(:failed), do: "text-[#a23a52]"
  defp result_tone(_state), do: "text-[#3a382f]"

  defp result(%{state: :succeeded, recorded: true}, _newest?), do: gettext("Recorded, not done")
  defp result(%{state: :succeeded}, _newest?), do: gettext("Handed on its result")
  defp result(%{state: :kept}, _newest?), do: gettext("Kept from the run before")
  defp result(%{state: :running}, true), do: gettext("Working…")

  defp result(%{state: :waiting, branches_total: total} = gate, _newest?) when total > 0,
    do: Page.gate_counts(gate)

  defp result(%{state: :waiting, type: type}, true) do
    case Library.kind(type) do
      :human -> gettext("Waits for a person")
      _other -> gettext("Waits for its time")
    end
  end

  defp result(%{state: state}, false) when state in [:waiting, :running],
    do: gettext("Woke and went on")

  defp result(%{state: :failed, error: error}, _newest?) when is_binary(error), do: error
  defp result(%{state: :failed}, _newest?), do: gettext("Failed")
  defp result(%{state: :skipped}, _newest?), do: gettext("Skipped")
  defp result(_row, _newest?), do: gettext("Stopped")

  ## The right column

  @doc "The facts of the run (#57, section 4): each `%{key, label, value}`, then a plugin's."
  attr(:facts, :list, required: true)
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
            <span :if={!fact[:navigate]}>{fact.value}</span>
          </dd>
        </div>
      </dl>
      {render_slot(@inner_block)}
    </Components.card>
    """
  end

  @doc """
  The journal (#57, section 5): a dark box with the run's last lines, each with its time, coloured
  by its kind, a caret while the run moves, and Copy.
  """
  attr(:lines, :list, required: true)
  attr(:moving, :boolean, default: false)
  attr(:copy, :any, required: true, doc: "the JS of the Copy button")

  def journal(assigns) do
    ~H"""
    <section
      class="rounded-2xl bg-[#1d1c22] p-4 text-[#e9e7f5] shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid="run-journal"
    >
      <div class="mb-3 flex items-center gap-2">
        <span class={["text-[12px] font-bold text-[#a9a6c9]", Components.mono_font()]}>&gt;_</span>
        <h2 class={["m-0 flex-1 text-[14px] font-semibold", Components.space_font()]}>
          {gettext("Journal")}
        </h2>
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
        <li :for={line <- @lines} class="mk-in flex gap-2" data-testid="run-journal-line">
          <span class="flex-none text-[#7d7a95]">{Calendar.strftime(line.at, "%H:%M:%S")}</span>
          <span class={journal_tone(line.kind)}>{line.message}</span>
        </li>
      </ol>
      <span :if={@moving} class="mk-caret mt-1 inline-block text-[#a9a6c9]">▍</span>
    </section>
    """
  end

  defp journal_tone(kind)
       when kind in ["step_failed", "run_failed", "step_retried", "run_resumed"],
       do: "text-[#f2c27a]"

  defp journal_tone(kind) when kind in ["step_done", "run_finished", "gate_closed"],
    do: "text-[#8fd9b4]"

  defp journal_tone("wait_opened"), do: "text-[#c4b2f2]"
  defp journal_tone("step_waiting"), do: "text-[#7d7a95]"
  defp journal_tone(_kind), do: "text-[#e9e7f5]"

  @doc "The journal's lines as plain text, for Copy."
  @spec journal_text([map()]) :: String.t()
  def journal_text(lines),
    do: Enum.map_join(lines, "\n", &"#{Calendar.strftime(&1.at, "%H:%M:%S")} #{&1.message}")
end
