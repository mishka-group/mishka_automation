# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.MemoryPanel do
  @moduledoc """
  "How it runs" on a memory workflow's Settings tab (#142, ADR 0017), drawn while the workflow runs
  in memory or is set to from its next publish:

    * **What it gives up**: no journal, no wait for a person, a run in flight lost if the server
      stops; and, while its site's memory runs are off, that it runs durable until a master turns
      them on.
    * **Its state** (`MishkaAutomationWeb.Templates.MemoryRows.row_state/2`, the site's when that
      holds over its own) and the presses the Control room's row has: Pause, Move to durable, Turn
      on again and Stop what is in flight. Each asks why first and offers Undo; the page hands
      them to `MishkaAutomationWeb.Control.Memory`, attached for the workflow's site, which also
      sends the numbers.
    * **Its numbers**: runs in flight against its cap and the last minute's, with p50 and p99
      (`MishkaAutomationWeb.Control.MemoryNumbers`, labelled), every node's each second, which
      the page hands it (`numbers`). It is drawn again when its site's memory runs are turned on
      or off (`seen`).
    * **Its cap** (`MishkaAutomation.Workflow.Page.MemoryCapForm`), saved with Undo, and **when it
      is full**, the live version's `on_full`.
    * **Its memory limits** (`MishkaAutomation.Workflow.Page.MemoryLimitsForm`, #163): when it
      is full, the failures kept and with their input, and one run in how many written down, put
      in its draft with Undo, so they hold from its next publish.
    * **Last failures** (`MishkaAutomation.MemoryFailure`), this server's, and a link to its kept
      memory runs on the Runs page (`mode=memory`).

  A person who may not change the workflow reads the same, without the presses or the form.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Memory, MemoryFailure}
  alias MishkaAutomation.Memory.{Admission, Control, Plan, Stats}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Workflow.Page.MemoryLimitsForm
  alias MishkaAutomation.Workflow.Readable
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Control.MemoryNumbers
  alias MishkaAutomationWeb.Run.Parts
  alias MishkaAutomationWeb.Templates.{MemoryRows, WorkflowParts}
  alias MishkaCmsCoreWeb.Live.Admin.UrlNames

  @names [prefix: "mf", filters: [:workflow]]

  @doc "Whether the panel is drawn for `workflow`: it runs in memory, or will from its next publish."
  @spec shown?(map()) :: boolean()
  def shown?(%{live_mode: :memory}), do: true
  def shown?(%{run_mode: :memory}), do: true
  def shown?(_workflow), do: false

  attr(:workflow, :map, required: true)
  attr(:actor, :map, required: true)
  attr(:may?, :boolean, required: true)
  attr(:round, :integer, default: 0)
  attr(:seen, :integer, default: 0, doc: "Moves when its site's memory settings changed.")
  attr(:numbers, :map, default: nil, doc: "Every node's numbers of it, as the page last heard.")

  @doc "The panel."
  def panel(assigns) do
    workflow = assigns.workflow
    on? = Memory.on?(workflow.site_id)
    site_state = if on?, do: Control.site_state(workflow.site_id), else: :off

    assigns =
      assign(assigns,
        on?: on?,
        live?: workflow.live_mode == :memory,
        rests: WorkflowParts.rests(workflow),
        site_state: site_state,
        pill: MemoryRows.row_state(site_state, workflow.memory_state),
        own_on?: workflow.memory_state in [nil, :on],
        site_held?: site_state != :on,
        in_flight: (assigns.numbers && assigns.numbers[:in_flight]) || in_flight(workflow),
        counts: (assigns.numbers && assigns.numbers[:counts]) || Stats.counts(workflow.id),
        cap_form: "memory-cap-#{workflow.id}-#{assigns.round}-#{workflow.memory_at_once}",
        limits: MemoryLimitsForm.defaults(Readable.of(workflow)),
        limits_form: "memory-limits-#{workflow.id}-#{assigns.round}",
        live_limits: live_limits(workflow.live_version_id),
        runs_path:
          Routes.runs_path(%{"workflow" => workflow.id, "mode" => "memory", "range" => "month"}),
        url_state:
          UrlNames.decode(
            %{"workflow" => workflow.id},
            Routes.workflow_path(workflow.id, "settings"),
            MemoryFailure,
            @names
          )
      )

    ~H"""
    <section
      class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid="memory-panel"
    >
      <div class="flex flex-wrap items-center gap-2.5">
        <span class="flex h-[30px] w-[30px] flex-none items-center justify-center rounded-[9px] bg-[#f2f1fc] text-[#4f4bcc]">
          <Components.glyph name="bolt" size={15} />
        </span>
        <h2 class={["m-0 flex-auto text-base font-semibold text-[#17161a]", Components.space_font()]}>
          {head(@on?)}
        </h2>
        <Components.pill
          :if={@live?}
          entry={@pill}
          class="px-[9px]! py-[3px]!"
          testid={"memory-state-#{@workflow.id}"}
        />
      </div>
      <p class="m-0 mt-2 text-xs font-medium text-[#6f6d68]">
        {gettext(
          "Each run is one task on a server: it answers in milliseconds and keeps no journal, never waits for a person, and a run in flight is lost if the server stops."
        )}
      </p>
      <p
        :if={not @live?}
        class="m-0 mt-2 text-xs font-semibold text-[#4f4bcc]"
        data-testid="memory-panel-next"
      >
        {gettext("It runs in memory from its next publish.")}
      </p>
      <p
        :if={not @on?}
        class="m-0 mt-2 rounded-xl bg-[#fdf3dc] px-3 py-2 text-xs font-semibold text-[#8a5a00]"
        data-testid="memory-panel-off"
      >
        {gettext(
          "Memory runs are off for this site, so it runs durable until a master turns them on in Automation's Settings, Memory runs."
        )}
      </p>

      <div :if={@live? and @on?} class="mt-4 grid grid-cols-2 gap-3">
        <.live_component
          module={MemoryNumbers}
          id={"memory-numbers-#{@workflow.id}"}
          workflow_id={@workflow.id}
          cap={@workflow.memory_at_once}
          in_flight={@in_flight}
          counts={@counts}
          labelled
        />
      </div>

      <div :if={@live? and @on? and @may?} class="mt-3 flex flex-wrap items-center gap-1.5">
        <Components.action_button
          :if={@own_on? and not @site_held?}
          icon="pause"
          why={@rests}
          class="h-8! px-2.5! text-[11.5px]!"
          phx-click="memory_press"
          phx-value-id={@workflow.id}
          phx-value-do="paused"
          data-testid={"memory-pause-#{@workflow.id}"}
        >
          {gettext("Pause")}
        </Components.action_button>
        <Components.action_button
          :if={@own_on? and not @site_held?}
          icon="swap"
          why={@rests}
          class="h-8! px-2.5! text-[11.5px]!"
          phx-click="memory_press"
          phx-value-id={@workflow.id}
          phx-value-do="durable"
          data-testid={"memory-durable-#{@workflow.id}"}
        >
          {gettext("Move to durable")}
        </Components.action_button>
        <Components.action_button
          :if={not @own_on? and not @site_held?}
          icon="play"
          why={@rests}
          class="h-8! px-2.5! text-[11.5px]!"
          phx-click="memory_press"
          phx-value-id={@workflow.id}
          phx-value-do="on"
          data-testid={"memory-on-#{@workflow.id}"}
        >
          {gettext("Turn on again")}
        </Components.action_button>
        <Components.action_button
          variant={:danger_outline}
          icon="stop"
          class="h-8! px-2.5! text-[11.5px]!"
          phx-click="memory_press"
          phx-value-id={@workflow.id}
          phx-value-do="cancelled"
          data-testid={"memory-cancel-#{@workflow.id}"}
        >
          {gettext("Stop what is in flight")}
        </Components.action_button>
      </div>

      <div class="mt-4 border-t border-[#f0efea] pt-4">
        <div :if={@may?} data-testid="memory-cap">
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@cap_form}
            resource={MishkaAutomation.Workflow.Page.MemoryCapForm}
            current_user={@actor}
            submit={:external}
            defaults={%{workflow_id: @workflow.id, memory_at_once: @workflow.memory_at_once}}
          />
          <div class="mt-2 flex justify-end">
            <Components.action_button
              variant={:primary}
              why={@rests}
              type="submit"
              form={@cap_form <> "-form"}
              class="h-8! text-[12.5px]!"
              data-testid="memory-cap-save"
            >
              {gettext("Save the cap")}
            </Components.action_button>
          </div>
        </div>
        <p
          :if={not @may?}
          class="m-0 text-xs font-medium text-[#5c5a54]"
          data-testid="memory-cap-read"
        >
          {cap_words(@workflow.memory_at_once)}
        </p>
        <p class="m-0 mt-3 text-xs font-medium text-[#5c5a54]" data-testid="memory-on-full">
          <span class="font-bold text-[#17161a]">{gettext("When it is full:")}</span>
          {full_words(@live_limits.on_full)}
          <span :if={@live_limits != @limits} class="font-semibold text-[#4f4bcc]">
            {gettext("Its saved limits hold from its next publish.")}
          </span>
        </p>
      </div>

      <div
        :if={@may?}
        class="mt-4 border-t border-[#f0efea] pt-4"
        data-testid={"memory-limits-#{@workflow.id}"}
      >
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("Its memory limits")}</h3>
        <p class="m-0 mt-1 mb-4 text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("They hold from its next publish; the live version keeps its own until then.")}
        </p>
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@limits_form <> "-" <> Integer.to_string(:erlang.phash2(@limits))}
          resource={MemoryLimitsForm}
          current_user={@actor}
          submit={:external}
          defaults={Map.put(@limits, :workflow_id, @workflow.id)}
        />
        <div class="mt-2 flex justify-end">
          <Components.action_button
            variant={:primary}
            why={@rests}
            type="submit"
            form={@limits_form <> "-" <> Integer.to_string(:erlang.phash2(@limits)) <> "-form"}
            class="h-8! text-[12.5px]!"
            data-testid="memory-limits-save"
          >
            {gettext("Save the limits")}
          </Components.action_button>
        </div>
      </div>

      <div class="mt-4 border-t border-[#f0efea] pt-4" data-testid="memory-failures">
        <div class="flex flex-wrap items-center gap-2">
          <h3 class="m-0 flex-auto text-[13px] font-bold text-[#17161a]">
            {gettext("Last failures")}
          </h3>
          <.link
            navigate={@runs_path}
            class="text-[11.5px] font-bold text-[#4f4bcc] hover:underline"
            data-testid={"memory-sampled-runs-#{@workflow.id}"}
          >
            {gettext("Its kept memory runs")}
          </.link>
        </div>
        <p class="m-0 mt-1 text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("This server's, the newest first; lost when it stops.")}
        </p>
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={failures_id(@workflow)}
          resource={MemoryFailure}
          current_user={@actor}
          url_state={@url_state}
        />
      </div>
    </section>
    """
  end

  @doc "The id of the \"Last failures\" table of `workflow`."
  @spec failures_id(map()) :: String.t()
  def failures_id(workflow), do: "memory-failures-#{workflow.id}"

  defp head(true), do: gettext("How it runs: in memory")
  defp head(false), do: gettext("How it runs: durable until memory runs are on for this site")

  defp in_flight(workflow) do
    Admission.workflows() |> Map.get(workflow.site_id, %{}) |> Map.get(workflow.id, 0)
  end

  # The live version's limits, from its kept plan; the defaults while none is kept.
  defp live_limits(version_id) do
    case version_id && Plan.cached(version_id) do
      %Plan{memory: memory} -> Map.take(memory, Map.keys(MemoryLimitsForm.defaults(nil)))
      _none -> MemoryLimitsForm.defaults(nil)
    end
  end

  defp cap_words(nil),
    do: gettext("At most at once in memory: the site's limit.")

  defp cap_words(cap),
    do: gettext("At most {$count} at once in memory, on all servers together.", count: cap)

  defp full_words("spill"), do: gettext("a start past a limit runs durable.")
  defp full_words(_reject), do: gettext("a start past a limit is refused with 429.")

  @doc "A failure's when and how it ended."
  def when_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex flex-col" data-testid="memory-failure">
      <span class="text-[12px] font-bold text-[#17161a]">
        {SiteClock.text(@record.at, "%H:%M:%S")}
      </span>
      <span class="text-[11px] font-medium text-[#be123c]">{outcome(@record.outcome)}</span>
    </span>
    """
  end

  @doc "A failure's step."
  def step_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="text-[12px] font-medium text-[#3a382f]">{@record.step || "—"}</span>
    """
  end

  @doc "Why a run failed, its event id, and its input where it is kept and may be read."
  def why_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex min-w-0 flex-col gap-0.5">
      <span class="text-[12px] font-medium text-[#3a382f]">{@record.error || "—"}</span>
      <span :if={@record.key} class={["text-[11px] text-[#8a8780]", Components.mono_font()]}>
        {@record.key}
      </span>
      <details :if={@record.input} class="text-[11px]">
        <summary class="cursor-pointer font-semibold text-[#4f4bcc]">
          {gettext("Show the input")}
        </summary>
        <pre class={["m-0 mt-1 whitespace-pre-wrap break-all", Components.mono_font()]}>{Parts.json(@record.input)}</pre>
      </details>
    </span>
    """
  end

  defp outcome(:failed), do: gettext("Failed")
  defp outcome(:timeout), do: gettext("Took too long")
  defp outcome(:over_budget), do: gettext("Over its budget")
  defp outcome(:crashed), do: gettext("Crashed")
  defp outcome(:cancelled), do: gettext("Stopped")
  defp outcome(other), do: to_string(other)
end
