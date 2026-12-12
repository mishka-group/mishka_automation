# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.StepType.Tabs.Runs do
  @moduledoc """
  The Recent runs tab of One step type (#63, #35): the latest steps of the type the site's runs
  made, newest first, each with its run's number and workflow and how it ended, each opening the
  run. A page of twelve is one query (`StepRun` of the type, with its run's number and workflow
  name), read off the page's first paint, into a stream; "Show older steps" reads the next page.

  The steps are the site's, read as the system as the page's numbers are
  (`MishkaAutomation.StepType.Page.Numbers`): the page opens only for the library or workflow
  area. A master on All sites has no site to read and is asked to pick one.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.StepRun
  alias MishkaAutomationWeb.{Components, Design, Routes}
  alias MishkaAutomationWeb.Decisions.Parts, as: Words
  alias MishkaAutomationWeb.Run.Page, as: RunPage

  @per 12
  @cols "grid-cols-[90px_minmax(0,1.5fr)_minmax(0,170px)_90px_110px]"

  @impl true
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(record: assigns.record, context: assigns.context)
      |> read_once()

    {:ok, new_socket}
  end

  defp read_once(%{assigns: %{shown: _read}} = socket), do: socket

  defp read_once(socket) do
    %{key: key, site_id: site_id} = socket.assigns.record

    socket
    |> assign(shown: 0, more?: false, loading?: true)
    |> stream(:steps, [])
    |> MishkaGervaz.Messages.start_async(:steps, fn -> page(key, site_id, 0) end)
  end

  @impl true
  def handle_async(:steps, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:steps, page.steps, reset: true)
      |> assign(shown: length(page.steps), more?: page.more?, loading?: false)

    {:noreply, new_socket}
  end

  def handle_async(:more, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:steps, page.steps, at: -1)
      |> assign(shown: socket.assigns.shown + length(page.steps), more?: page.more?)

    {:noreply, new_socket}
  end

  def handle_async(_name, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, loading?: false)}

  @doc """
  A page of the steps of the type `key` the runs of `site_id` made, newest first, after `offset`:
  `%{steps: [...], more?: bool}`. No site reads none. One query.
  """
  @spec page(String.t(), String.t() | nil, non_neg_integer()) :: %{
          steps: list(),
          more?: boolean()
        }
  def page(_key, nil, _offset), do: %{steps: [], more?: false}

  def page(key, site_id, offset) do
    StepRun
    |> Ash.Query.filter(type == ^key)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.select([:id, :step_id, :state, :run_ms, :inserted_at, :finished_at, :run_id])
    |> Ash.Query.load(run: [:number, :sandbox, workflow: [:name]])
    |> Ash.Query.limit(@per + 1)
    |> Ash.Query.offset(offset)
    |> Ash.read(tenant: site_id, authorize?: false)
    |> case do
      {:ok, steps} -> %{steps: Enum.take(steps, @per), more?: length(steps) > @per}
      {:error, _error} -> %{steps: [], more?: false}
    end
  end

  @impl true
  def handle_event("more", _params, socket) do
    %{record: %{key: key, site_id: site_id}, shown: shown} = socket.assigns

    {:noreply,
     MishkaGervaz.Messages.start_async(socket, :more, fn -> page(key, site_id, shown) end)}
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :cols, @cols)

    ~H"""
    <section
      class="overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid="step-type-runs"
    >
      <div class="px-5 pt-4 pb-3">
        <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Recent runs that used it")}
        </h2>
        <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
          {if @record.site_id,
            do: gettext("The latest steps of this type, newest first. Press one to open its run."),
            else: gettext("Pick a site in the top bar to see its runs.")}
        </div>
      </div>
      <Components.list_state
        :if={@loading?}
        status={:loading}
        rows={3}
        testid="step-type-runs-loading"
      />
      <Components.list_state
        :if={@shown == 0 and not @loading?}
        status={:empty}
        title={gettext("No run used it yet")}
        text={gettext("A run that reaches a step of this type shows here.")}
        testid="step-type-runs-empty"
      />
      <div :if={@shown > 0} class="overflow-x-auto">
        <div
          class={["min-w-[620px] max-[980px]:px-5 max-[980px]:pt-1", Components.card_mode(:frame)]}
          role="table"
        >
          <Components.list_head cols={@cols} class={Components.card_mode(:head)}>
            <span>{gettext("Run")}</span>
            <span>{gettext("Workflow")}</span>
            <span>{gettext("How it ended")}</span>
            <span>{gettext("Took")}</span>
            <span class="text-right">{gettext("When")}</span>
          </Components.list_head>
          <div id={"step-type-runs-#{@record.key}"} phx-update="stream">
            <Components.list_row
              :for={{dom_id, step} <- @streams.steps}
              id={dom_id}
              cols={@cols}
              navigate={Routes.run_path(step.run_id)}
              class={Components.card_mode(:row)}
              data-testid="step-type-run"
              data-state={step.state}
            >
              <span class={[
                "text-xs font-semibold text-[#17161a]",
                Components.mono_font(),
                Components.card_mode(:cell)
              ]}>
                <Components.card_label>{gettext("Run")}</Components.card_label>
                #{step.run && step.run.number}
              </span>
              <span class={["min-w-0", Components.card_mode(:cell)]}>
                <Components.card_label>{gettext("Workflow")}</Components.card_label>
                <span class="block max-w-full truncate text-[12.5px] font-semibold text-[#17161a]">
                  {step.run && step.run.workflow && step.run.workflow.name}
                </span>
                <span class={[
                  "block max-w-full truncate text-[11px] text-[#6f6d68]",
                  Components.mono_font()
                ]}>
                  {step.step_id}
                </span>
              </span>
              <span class={Components.card_mode(:cell)}>
                <Components.card_label>{gettext("How it ended")}</Components.card_label>
                <span class="inline-flex flex-wrap items-center gap-1">
                  <Components.pill entry={state(step)} testid="step-type-run-state" />
                  <Components.sandbox_tag :if={step.run.sandbox} />
                </span>
              </span>
              <span
                class={[
                  "text-xs text-[#5c5a54]",
                  Components.mono_font(),
                  Components.card_mode(:cell)
                ]}
                data-testid="step-type-run-took"
              >
                <Components.card_label>{gettext("Took")}</Components.card_label>
                {RunPage.took(step) || "—"}
              </span>
              <span class={[
                "text-right text-xs font-medium text-[#6f6d68]",
                Components.card_mode(:cell)
              ]}>
                <Components.card_label>{gettext("When")}</Components.card_label>
                {Words.ago(step.inserted_at)}
              </span>
            </Components.list_row>
          </div>
        </div>
      </div>
      <div :if={@more?} class="px-5 py-3">
        <button
          type="button"
          phx-click="more"
          phx-target={@myself}
          class="mk-b2 inline-flex h-9 cursor-pointer items-center justify-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
          data-testid="step-type-runs-more"
        >
          {gettext("Show older steps")}
        </button>
      </div>
    </section>
    """
  end

  defp state(%{state: :succeeded}), do: Design.run_state(:ok)
  defp state(%{state: :failed}), do: Design.run_state(:fail)
  defp state(%{state: :waiting}), do: Design.run_state(:wait)
  defp state(%{state: :running}), do: Design.run_state(:run)
  defp state(_step), do: Design.run_state(:stopped)
end
