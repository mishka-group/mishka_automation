# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.MachineTabs do
  @moduledoc """
  The tabs of a machine's page (#71, design board Machine), parts of `automation.agents.machine`
  (`MishkaAutomation.Hooks.MachinePage`), given the machine as `record`.

  Real: its facts, what it may do, the calls its agent made through the hub (the hub's own log kept
  to its client, `MishkaAutomation.HubCall`), the tasks it took and the ones on it now
  (`MishkaAutomation.Coding.Machines.Work`), the steps set to run on it
  (`MishkaAutomation.Coding.Machines.Steps`), and its settings.

  ## Test ids

  `machine-facts`, `machine-owner`, `machine-hub`, `machine-add-runner`, `machine-rules`,
  `machine-now`, `machine-now-task` (with `data-task`), `machine-now-none`, `machine-tasks`,
  `machine-tasks-kind-all|factory|step|eval`, `machine-steps`,
  `machine-step` (with `data-step`, `data-state`), `machine-step-workflow`, `machine-step-off`,
  `machine-step-model`, `machine-step-here`, `machine-steps-more`, `machine-steps-none`, `machine-activity`,
  `machine-log-all`, `machine-log-refused`, `machine-no-log`, `machine-settings`,
  `machine-settings-dirty`, `machine-settings-discard`, `machine-settings-save`,
  `machine-new-key`, `machine-danger-unpair`, `machine-open-plugin`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Dispatch.Ready
  alias MishkaAutomation.Coding.Machines.{EditForm, Price}
  alias MishkaAutomation.{CodingTask, HubCall, Meanwhile}
  alias MishkaAutomationWeb.Coding.{MachineChoices, MachineWords, TaskWords}
  alias MishkaAutomationWeb.{Components, Design, PersonLink, Routes}

  @form "machine-settings-"
  @edited [:name, :owner_id, :project_ids, :at_once, :hours, :wait_hours, :when_off]

  @doc "What the ids of the Settings tab's form start with."
  @spec form() :: String.t()
  def form, do: @form

  @doc "The Overview tab."
  def overview(assigns) do
    %{record: record, context: context} = assigns

    assigns =
      assign(assigns,
        open?: MachineWords.open?(record),
        owner_page: PersonLink.path(record.owner_id, record.owner_text, context.actor)
      )

    ~H"""
    <div class="grid grid-cols-[minmax(0,1fr)_minmax(0,1.25fr)] items-start gap-4 max-[980px]:grid-cols-1">
      <div class="flex min-w-0 flex-col gap-4">
        <Components.block title={gettext("Facts")} testid="machine-facts">
          <Components.facts rows={MachineWords.facts(@record)} />
          <div class="flex flex-wrap gap-2 px-5 pb-5">
            <Components.action_button
              :if={@owner_page}
              icon="user"
              navigate={@owner_page}
              data-testid="machine-owner"
            >
              {gettext("Profile of {$name}", name: @record.owner_text)}
            </Components.action_button>
            <Components.action_button
              icon="server"
              navigate={Routes.hub_path()}
              data-testid="machine-hub"
            >
              {gettext("The hub address it uses")}
            </Components.action_button>
            <Components.action_button
              :if={@record.kind == :mcp and @record.state != :unpaired}
              icon="plug"
              phx-click="machine_runner"
              data-testid="machine-add-runner"
            >
              {gettext("Add the runner")}
            </Components.action_button>
          </div>
        </Components.block>
        <Components.block
          title={gettext("What it may do")}
          sub={gettext("The machine is only a place to work. The rules stay on the server.")}
          testid="machine-rules"
        >
          <div class="flex flex-col gap-1.5 px-5 pb-5">
            <div
              :for={{rule, answer, tone} <- MachineWords.rules(@record)}
              class="flex items-center justify-between gap-2 rounded-xl border border-[#f0efea] bg-[#faf9f6] px-[11px] py-2"
            >
              <span class="text-[12.5px] font-semibold text-[#17161a]">{rule}</span>
              <Components.pill entry={Map.put(Design.tone(tone), :label, answer)} />
            </div>
          </div>
        </Components.block>
      </div>
      <div class="min-w-0">
        <Components.block
          title={gettext("On it now")}
          sub={now_sub(@record, @open?)}
          testid="machine-now"
        >
          <:actions><Components.pill entry={live(@open?)} /></:actions>
          <.link
            :for={task <- @context.work.now}
            navigate={Routes.coding_job_path(task.id)}
            class="mk-row flex items-center gap-3 border-t border-[#f0efea] px-5 py-3 text-inherit no-underline"
            data-testid="machine-now-task"
            data-task={task.id}
          >
            <span class="flex h-8 w-8 flex-none items-center justify-center rounded-[10px] bg-[#eeedfb] text-[#4f4bcc]">
              <Components.glyph name="git" size={15} />
            </span>
            <span class="min-w-0 flex-auto">
              <span class="block text-[13px] font-bold text-[#17161a] [overflow-wrap:anywhere]">
                {task.title}
              </span>
              <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
                {MachineWords.from(task)}
              </span>
              <span
                class="mt-[7px] block h-1 overflow-hidden rounded-[3px] bg-[#e4e2f7]"
                aria-hidden="true"
              >
                <span
                  class="mk-stripes block h-full rounded-[3px] bg-[#6d69e6] transition-[width] duration-900"
                  style={"width: #{MachineWords.width(task)}%"}
                ></span>
              </span>
            </span>
            <Components.pill entry={TaskWords.state(task)} />
          </.link>
          <div
            :if={@context.work.now == []}
            class="flex flex-col items-center gap-1.5 border-t border-[#f0efea] px-5 py-[30px] text-center"
            data-testid="machine-now-none"
          >
            <span class="flex h-10 w-10 items-center justify-center rounded-xl bg-[#f2f1ec] text-[#5c5a54]">
              <Components.glyph name="pause" size={18} />
            </span>
            <p class="m-0 text-sm font-bold text-[#17161a]">{elem(now(@record), 0)}</p>
            <p class="m-0 max-w-[380px] text-xs font-medium text-[#6f6d68]">
              {elem(now(@record), 1)}
            </p>
          </div>
        </Components.block>
      </div>
    </div>
    """
  end

  defp unpair_text(%{paired_at: nil}),
    do: gettext("It never connected. Its pairing code stops at once and it leaves the list.")

  defp unpair_text(%{state: :key_ended}),
    do: gettext("Its key does not work any more. Unpaired, it leaves the list.")

  defp unpair_text(%{key_name: name}) when is_binary(name),
    do:
      gettext("Its key \"{$name}\" stops at once, unless you keep it, and it leaves the list.",
        name: name
      )

  defp unpair_text(_machine), do: gettext("Its key stops at once and it leaves the list.")

  defp now_sub(%{kind: :server}, true), do: gettext("The checks that run on it now.")
  defp now_sub(_machine, true), do: gettext("What its agent holds right now.")
  defp now_sub(_machine, false), do: gettext("Nothing moves on it right now.")

  defp live(true),
    do: :ok |> Design.tone() |> Map.merge(%{label: gettext("Live"), pulse: "mk-pulse-g"})

  defp live(false), do: Map.put(Design.tone(:mute), :label, gettext("Not connected"))

  defp now(%{state: :connected, kind: :server}),
    do:
      {gettext("It holds nothing right now"),
       gettext("A task shows here while the runner checks what an agent handed in.")}

  defp now(%{state: :connected}),
    do:
      {gettext("It holds nothing right now"),
       gettext("A task shows here as soon as its agent claims one.")}

  defp now(%{state: state}) when state in [:waiting, :not_paired, :unpaired],
    do: {gettext("It is not paired"), gettext("Pair it first. Then work can be sent to it.")}

  defp now(%{state: :paused}),
    do: {gettext("It is paused"), gettext("It takes no new task until it takes work again.")}

  defp now(%{state: :key_ended}),
    do:
      {gettext("Its key does not work any more"),
       gettext("Give the machine a new key. Then its agent can claim a task again.")}

  defp now(%{kind: :mcp}),
    do:
      {gettext("Its agent does not call"),
       gettext("Work shows here when the agent calls again and claims a task.")}

  defp now(_runner),
    do:
      {gettext("Its runner does not answer"),
       gettext("Work shows here when the runner calls again.")}

  @doc "The Tasks tab: the tasks it took, all or of one kind."
  def tasks(assigns) do
    %{work: work, kind: kind} = assigns.context

    # One that took nothing says so, whatever kind the address names.
    assigns =
      assign(assigns,
        resource: CodingTask,
        kind: if(work.all == 0, do: "all", else: kind),
        kinds: [
          {"all", gettext("All"), work.all},
          {"factory", gettext("Factory tasks"), work.factory},
          {"step", gettext("Workflow steps"), work.step}
          | if(work.eval > 0, do: [{"eval", gettext("Eval cases"), work.eval}], else: [])
        ]
      )

    ~H"""
    <Components.block
      title={gettext("Tasks it took")}
      sub={
        gettext("Only the server's checks pass a task, whoever did the work. Press a row to open it.")
      }
      testid="machine-tasks"
    >
      <:actions>
        <Components.segmented
          label={gettext("Which tasks")}
          value={@kind}
          options={
            for {key, label, count} <- @kinds,
                do: %{
                  value: key,
                  label: label,
                  count: count,
                  patch: Routes.machine_path(@record.id, "tasks") <> kind_query(key)
                }
          }
          testid="machine-tasks-kind"
        />
      </:actions>
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id={"machine-tasks-" <> @kind}
        resource={@resource}
        current_user={@context.actor}
        fixed_filters={%{machine: @record.id, kind: @kind}}
      />
    </Components.block>
    """
  end

  defp kind_query("all"), do: ""
  defp kind_query(kind), do: "&kind=" <> kind

  @doc "The Steps here tab: the steps of the workflows the person may read that name the machine."
  def steps(assigns) do
    assigns =
      assign(assigns,
        list: assigns.context.steps,
        columns: "grid-cols-[minmax(0,1.2fr)_minmax(0,1.4fr)_120px_minmax(0,1.2fr)_150px]"
      )

    ~H"""
    <Components.block
      title={gettext("Steps set to run here")}
      sub={
        gettext(
          "In the builder, \"Who does the work\" of these steps names this machine. Press a row to open its workflow."
        )
      }
      testid="machine-steps"
    >
      <div
        :if={@list.rows != []}
        class={[
          "grid gap-3 border-t border-[#f0efea] bg-[#faf9f6] px-5 py-2 text-[11px] font-bold text-[#6f6d68] max-[760px]:hidden",
          @columns
        ]}
        aria-hidden="true"
      >
        <span>{gettext("Step")}</span>
        <span>{gettext("Workflow")}</span>
        <span>{gettext("Project")}</span>
        <span>{gettext("When this machine is off")}</span>
        <span class="text-end">{gettext("Actions")}</span>
      </div>
      <div
        :for={row <- @list.rows}
        class={[
          "mk-row relative grid items-center gap-x-3 gap-y-1.5 border-t border-[#f0efea] px-5 py-3 max-[760px]:grid-cols-1",
          @columns
        ]}
        data-testid="machine-step"
        data-step={row.step_id}
        data-state={row.state}
      >
        <span class="min-w-0">
          <span class="block text-[13px] font-bold text-[#17161a] [overflow-wrap:anywhere]">
            {row.step}
          </span>
          <span
            :if={MachineWords.step_note(row)}
            class="block text-[11.5px] font-medium text-[#6f6d68]"
          >
            {MachineWords.step_note(row)}
          </span>
        </span>
        <.link
          navigate={Routes.workflow_path(row.workflow_id)}
          class="truncate text-[12.5px] font-bold text-[#4f4bcc] no-underline after:absolute after:inset-0"
          data-testid="machine-step-workflow"
        >
          {row.workflow}
        </.link>
        <span class="min-w-0"><Components.chip :if={row.project}>{row.project}</Components.chip></span>
        <span class="text-xs font-medium text-[#6f6d68]" data-testid="machine-step-off">
          {MachineWords.step_off(row, @record)}
        </span>
        <span class="relative z-[1] flex justify-end max-[760px]:justify-start">
          <Components.action_button
            :if={MachineWords.moves?(row, @record)}
            phx-click="machine_step_model"
            phx-value-step={row.id}
            data-testid="machine-step-model"
          >
            {gettext("Use the API model")}
          </Components.action_button>
          <Components.action_button
            :if={row.state == :moved and @record.state != :unpaired}
            phx-click="machine_step_here"
            phx-value-step={row.id}
            data-testid="machine-step-here"
          >
            {gettext("Run it here again")}
          </Components.action_button>
        </span>
      </div>
      <div
        :if={@list.more?}
        class="flex justify-center border-t border-[#f0efea] px-5 py-3"
      >
        <Components.action_button phx-click="machine_steps_more" data-testid="machine-steps-more">
          {gettext("Show more")}
        </Components.action_button>
      </div>
      <div
        :if={@list.rows == []}
        class="flex flex-col items-center gap-1.5 border-t border-[#f0efea] px-5 py-[30px] text-center"
        data-testid="machine-steps-none"
      >
        <p class="m-0 text-sm font-bold text-[#17161a]">{gettext("No step runs here yet")}</p>
        <p class="m-0 max-w-[420px] text-xs font-medium text-[#6f6d68]">
          {gettext(
            "Open a workflow in the builder, pick an AI step and set \"Who does the work\" to this machine."
          )}
        </p>
        <Components.action_button
          class="mt-1.5"
          navigate={Routes.workflows_path()}
          data-testid="machine-steps-workflows"
        >
          {gettext("Open Workflows")}
        </Components.action_button>
      </div>
    </Components.block>
    """
  end

  @doc "The Activity tab: every call its agent made through the hub."
  def activity(assigns) do
    assigns = assign(assigns, resource: HubCall, refused?: assigns.context.log == "refused")

    ~H"""
    <Components.dark_block
      tag="section"
      class="rounded-2xl px-5 py-[18px] text-white"
      data-testid="machine-activity"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <h2 class="m-0 text-[13px] font-bold text-white">{gettext("What its agent did")}</h2>
        <div class="flex gap-1.5">
          <.link
            :for={
              {key, label, on?} <- [
                {"all", gettext("All"), !@refused?},
                {"refused", gettext("Refused or sent back"), @refused?}
              ]
            }
            patch={Routes.machine_path(@record.id, "activity") <> log_query(key)}
            aria-current={on? && "page"}
            class={[
              "inline-flex h-7 items-center rounded-lg px-3 text-xs font-bold no-underline",
              (on? && "bg-[#2c2a31] text-white") || "text-[#a8a5a0]"
            ]}
            data-testid={"machine-log-" <> key}
          >
            {label}
          </.link>
        </div>
      </div>
      <p class="mt-[5px] mb-0 text-xs font-medium leading-[1.5] text-[#b3b0a8]">
        {gettext(
          "Every call of the agent goes through the hub, so it is all here from its pairing on, whoever owns the machine. The log keeps {$days} days.",
          days: HubCall.keep_days()
        )}
      </p>
      <div :if={@record.hub_client_id} class="mt-3">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={"machine-calls-" <> @context.log}
          resource={@resource}
          current_user={@context.actor}
          fixed_filters={
            Map.merge(
              %{client: @record.hub_client_id, since: DateTime.to_iso8601(@record.paired_at)},
              (@refused? && %{outcome: "not_done"}) || %{}
            )
          }
        />
      </div>
      <p
        :if={is_nil(@record.hub_client_id)}
        class="mt-3 mb-0 rounded-[10px] border border-dashed border-[#3a3842] p-3.5 text-center text-xs font-semibold text-[#a8a5a0]"
        data-testid="machine-no-log"
      >
        {no_log(@record)}
      </p>
    </Components.dark_block>
    """
  end

  defp log_query("refused"), do: "&log=refused"
  defp log_query(_all), do: ""

  defp no_log(%{kind: :mcp}), do: gettext("It did nothing yet.")
  defp no_log(_runner), do: gettext("A runner's agent calls the hub once tasks are sent to it.")

  @doc "The Settings tab, and its danger zone."
  def settings(assigns) do
    assigns = assign(assigns, form_id: @form <> "#{assigns.context.form_round}", form: EditForm)

    ~H"""
    <div class="grid grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1">
      <%!-- The list of projects opens below the card's end. --%>
      <div class="min-w-0 [&>*]:overflow-visible!">
        <Components.block
          title={gettext("Settings of this machine")}
          sub={gettext("They are kept on the server. The machine itself holds only its key.")}
          testid="machine-settings"
        >
          <:actions>
            <span
              :if={@context.dirty?}
              class="mk-in rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]"
              data-testid="machine-settings-dirty"
            >
              {gettext("Changes not saved")}
            </span>
          </:actions>
          <div class="px-5 pb-5">
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={@form_id}
              resource={@form}
              current_user={@context.actor}
              submit={:external}
              notify_dirty
              defaults={form_values(@record, "all")}
            />
            <div class="mt-[18px] flex justify-end gap-2">
              <Components.action_button
                class="h-10!"
                phx-click="machine_discard"
                data-testid="machine-settings-discard"
              >
                {gettext("Discard")}
              </Components.action_button>
              <Components.action_button
                variant={:primary}
                type="submit"
                form={@form_id <> "-form"}
                phx-disable-with={gettext("Saving…")}
                data-testid="machine-settings-save"
              >
                {gettext("Save changes")}
              </Components.action_button>
            </div>
          </div>
        </Components.block>
      </div>
      <div class="min-w-0">
        <Components.block title={gettext("Danger zone")} testid="machine-danger">
          <div class="flex flex-col gap-2.5 px-5 pb-5">
            <.danger
              title={gettext("Make a new key")}
              text={
                gettext(
                  "The old key stops at once. The machine must be paired again with a new code."
                )
              }
            >
              <Components.action_button
                class="border-[#f0d5dc]! text-[#a23a52]!"
                phx-click="machine_new_key"
                disabled={@record.state == :unpaired}
                data-testid="machine-new-key"
              >
                {gettext("New key")}
              </Components.action_button>
            </.danger>
            <.danger
              :if={@record.kind != :server}
              title={gettext("Unpair this machine")}
              text={unpair_text(@record)}
            >
              <Components.action_button
                class="border-[#f0d5dc]! text-[#a23a52]!"
                phx-click="machine_unpair"
                disabled={@record.state == :unpaired}
                data-testid="machine-danger-unpair"
              >
                {gettext("Unpair")}
              </Components.action_button>
            </.danger>
            <.danger
              :if={@record.kind == :server}
              title={gettext("The server runner cannot be unpaired")}
              text={
                gettext(
                  "It is part of this install. Turn off the plugin \"Coding agents\" in Settings to stop it."
                )
              }
            >
              <Components.action_button
                navigate={Routes.plugin_path(Coding.plugin())}
                data-testid="machine-open-plugin"
              >
                {gettext("Open the plugin")}
              </Components.action_button>
            </.danger>
          </div>
        </Components.block>
      </div>
    </div>
    """
  end

  attr(:title, :string, required: true)
  attr(:text, :string, required: true)
  slot(:inner_block, required: true)

  defp danger(assigns) do
    ~H"""
    <div class="flex items-center gap-3 rounded-xl border border-[#f0efea] bg-[#faf9f6] px-3 py-[11px]">
      <div class="min-w-0 flex-1">
        <h3 class="m-0 text-[12.5px] font-bold text-[#17161a]">{@title}</h3>
        <p class="m-0 text-[11.5px] font-medium text-[#6f6d68]">{@text}</p>
      </div>
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc "The values `MishkaAutomation.Coding.Machines.EditForm` opens with, for its `part`."
  @spec form_values(map(), String.t()) :: map()
  def form_values(machine, part) do
    price = EditForm.Save.shown(machine)

    machine
    |> Map.take([:owner_id, :at_once, :wait_hours, :project_ids])
    |> Map.merge(price)
    |> Map.merge(%{
      opened: machine |> Map.take(@edited) |> Map.merge(price) |> Meanwhile.opened(),
      price_from: to_string(price.price_from),
      price_model: Price.model(machine),
      price_listed:
        machine |> Map.put(:price, nil) |> Ready.model() |> MachineChoices.listed_text(),
      machine_id: machine.id,
      site_id: machine.site_id,
      part: part,
      most: MachineChoices.most(machine),
      name: to_string(machine.name),
      hours: to_string(machine.hours),
      when_off: to_string(machine.when_off)
    })
  end
end
