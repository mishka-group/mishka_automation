# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.CodingMachineTasks do
  @moduledoc """
  "Tasks it took" of a machine's page (#71, design board Machine), the template of
  `MishkaAutomation.CodingTask`'s table (`MishkaAutomation.Resources.Fragments.CodingTaskAdmin`): one
  row a task with where it came from, its kind, when its agent last called and how far it is. A row
  opens the task.

  ## Test ids

  `machine-task` (with `data-task`, `data-state`), `machine-tasks-loading`, `machine-tasks-error`,
  `machine-tasks-empty`, `machine-tasks-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.Coding.{MachineWords, TaskWords}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Templates.{Helpers, WorkflowParts}
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @grid "grid grid-cols-[minmax(0,1.5fr)_minmax(0,1.4fr)_130px_90px_190px] items-center gap-3"

  @impl true
  def name, do: :coding_machine_tasks

  @impl true
  def label, do: gettext("Tasks it took")

  @impl true
  def icon, do: "hero-queue-list"

  @impl true
  def description, do: gettext("The coding tasks a machine worked on")

  @impl true
  def render(assigns) do
    state = assigns.state
    counts = Shared.table_counts(state)

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:shown, counts.shown)
      |> assign(:more?, counts.more?)
      |> assign(:kind, Helpers.filter_value(state, :kind))
      |> assign(:loading?, state.loading in [:initial, :loading] and state.loading_type != :more)
      |> assign(:failed?, state.loading == :error and counts.shown == 0)

    ~H"""
    <div id={@static.id}>
      <div class={Components.card_mode(:frame)}>
        <div class={[
          @grid,
          "border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
          Components.card_mode(:head)
        ]}>
          <span>{gettext("Task")}</span>
          <span>{gettext("From")}</span>
          <span>{gettext("Kind")}</span>
          <span>{gettext("When")}</span>
          <span>{gettext("State")}</span>
        </div>
        <Components.list_state
          :if={@loading? and @shown == 0}
          status={:loading}
          testid="machine-tasks-loading"
        />
        <div id={"#{@static.id}-rows"} phx-update="stream" class={@loading? && "opacity-60"}>
          <.render_item
            :for={{id, record} <- @stream}
            id={id}
            record={record}
            static={@static}
            state={@state}
          />
        </div>
        <Components.list_state
          :if={@failed?}
          status={:error}
          title={gettext("The tasks could not be read")}
          text={gettext("Nothing was changed. Load the page again in a moment.")}
          testid="machine-tasks-error"
        />
        <Components.list_state
          :if={!@loading? and !@failed? and @shown == 0}
          status={:empty}
          title={empty_title(@kind)}
          text={empty_text(@kind)}
          testid="machine-tasks-empty"
        />
      </div>
      <div :if={@more?} class="flex justify-center py-3" data-testid="machine-tasks-more">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show 20 more")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  defp empty_title(kind) when kind in ~w(factory step eval), do: gettext("Nothing of this kind")
  defp empty_title(_all), do: gettext("It took no task yet")

  defp empty_text(kind) when kind in ~w(factory step eval),
    do: gettext("It took other kinds of work. Choose \"All\".")

  defp empty_text(_all),
    do:
      gettext(
        "A task shows here when its agent claims one, or when a step that is set to run here starts."
      )

  @impl true
  def render_item(assigns) do
    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:entry, TaskWords.state(assigns.record))
      |> assign(:new?, TableTemplate.just_arrived?(assigns.record))

    ~H"""
    <.link
      id={@id}
      navigate={Routes.coding_job_path(@record.id)}
      class={[
        @grid,
        "mk-row border-b border-[#f0efea] bg-white px-5 py-3 text-[#1b1a18] no-underline",
        Components.card_mode(:row),
        @new? && "mk-new"
      ]}
      data-testid="machine-task"
      data-task={@record.id}
      data-state={@record.state}
    >
      <span class={[
        "min-w-0 text-[13px] font-bold text-[#17161a] [overflow-wrap:anywhere]",
        Components.card_mode(:wide)
      ]}>
        {@record.title}
      </span>
      <span class={["min-w-0", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("From")}</Components.card_label>
        <span class="block truncate text-xs font-medium text-[#6f6d68]">
          {MachineWords.from(@record)}
        </span>
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("Kind")}</Components.card_label>
        <Components.chip>{MachineWords.work(@record)}</Components.chip>
      </span>
      <span class={[
        "text-[11.5px] text-[#5c5a54]",
        Components.mono_font(),
        Components.card_mode(:cell)
      ]}>
        <Components.card_label>{gettext("When")}</Components.card_label>
        {WorkflowParts.ago(@record.last_call_at || @record.inserted_at)}
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("State")}</Components.card_label>
        <Components.pill entry={@entry} />
      </span>
    </.link>
    """
  end
end
