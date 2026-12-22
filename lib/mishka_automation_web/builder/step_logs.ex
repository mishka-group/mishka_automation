# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.StepLogs do
  @moduledoc """
  The Logs chip of a step (#33): what the step did in its latest runs, newest first, streamed, ten
  at a time with "Show more", and three numbers over them: how many finished well, the usual time
  and the cost of a run (none is recorded yet). One read per page.
  """
  use Phoenix.LiveComponent
  alias MishkaAutomation.Engine.Errors
  alias MishkaAutomation.Plugins
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.{StepRun, Workflow}

  @page 10

  @impl true
  def mount(socket), do: {:ok, assign(socket, loaded: nil, more?: false, counts: nil)}

  @impl true
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> first_page()

    {:ok, new_socket}
  end

  defp first_page(%{assigns: %{loaded: step_id, step: %{id: step_id}}} = socket), do: socket

  defp first_page(socket) do
    {rows, more?} = page(socket.assigns, 0)

    socket
    |> assign(loaded: socket.assigns.step.id, more?: more?, offset: length(rows))
    |> assign(:counts, counts(rows))
    |> stream(:rows, rows, reset: true)
  end

  @impl true
  def handle_event("more", _params, socket) do
    {rows, more?} = page(socket.assigns, socket.assigns.offset)

    new_socket =
      socket
      |> assign(more?: more?, offset: socket.assigns.offset + length(rows))
      |> stream(:rows, rows)

    {:noreply, new_socket}
  end

  defp page(%{session: session, step: step, current_user: actor}, offset) do
    workflow_id = session.resource_id

    with {:ok, workflow} <- Ash.get(Workflow, workflow_id, action: :read_any, actor: actor),
         {:ok, rows} <-
           StepRun
           |> Ash.Query.filter(run.workflow_id == ^workflow_id and step_id == ^step.id)
           |> Ash.Query.calculate(:asks, :boolean, asks())
           |> Ash.Query.calculate(:held, :boolean, held())
           |> Ash.Query.sort(inserted_at: :desc)
           |> Ash.Query.offset(offset)
           |> Ash.Query.limit(@page + 1)
           |> Ash.read(actor: actor, tenant: workflow.site_id) do
      {Enum.take(rows, @page), length(rows) > @page}
    else
      _refused -> {[], false}
    end
  end

  # Whether the step waits on its own open card (an agent that asks before it uses a tool), read
  # with the rows.
  defp asks do
    Ash.Expr.expr(
      state == :waiting and
        exists(
          MishkaAutomation.Wait,
          run_id == parent(run_id) and step_id == parent(step_id) and kind == :decision and
            state == :open
        )
    )
  end

  # Whether the step waits for room in a budget, read with the rows.
  defp held do
    Ash.Expr.expr(
      state == :waiting and
        exists(
          MishkaAutomation.Wait,
          run_id == parent(run_id) and step_id == parent(step_id) and purpose == :budget and
            state == :open
        )
    )
  end

  defp counts(rows) do
    finished = Enum.filter(rows, &(&1.state in [:succeeded, :failed]))

    times =
      for row <- finished, row.finished_at, do: DateTime.diff(row.finished_at, row.inserted_at)

    %{
      well: Enum.count(finished, &(&1.state == :succeeded)),
      finished: length(finished),
      usual: usual(times)
    }
  end

  # The usual time is the mean of the finished ones, in seconds.
  defp usual([]), do: nil
  defp usual(times), do: div(Enum.sum(times), length(times))

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} data-testid="step-logs">
      <p class="m-0 mb-2 text-[11.5px] font-medium text-(--pb-text-hint)">
        {gettext("What this step did in its latest runs. Open one to read its full log.")}
      </p>
      <div class="mb-2.5 grid grid-cols-3 gap-1.5 text-center">
        <.number label={gettext("Finished well")} value={"#{@counts.well}/#{@counts.finished}"} />
        <.number
          label={gettext("Usual time")}
          value={@counts.usual && gettext("{$s} s", s: @counts.usual)}
        />
        <.number label={gettext("Cost a run")} value={nil} />
      </div>
      <div id={"#{@id}-rows"} phx-update="stream" class="space-y-1.5">
        <div
          class="hidden only:block text-[12px] font-medium text-(--pb-text-hint)"
          id={"#{@id}-none"}
        >
          {gettext("This step has not run yet.")}
        </div>
        <div
          :for={{dom_id, row} <- @streams.rows}
          id={dom_id}
          data-testid="step-log-row"
          class="flex items-start gap-2 rounded-[10px] border border-(--pb-border) bg-(--pb-float) px-2.5 py-2"
        >
          <span class={["mt-1 size-2 flex-none rounded-full", dot(row)]} />
          <span class="min-w-0 flex-1">
            <span class="block truncate text-[12px] font-bold text-(--pb-ink)">{what(row)}</span>
            <span class="block text-[11px] font-medium text-(--pb-text-hint)">
              {gettext("run {$id} · {$time} · attempt {$n}",
                id: String.slice(row.run_id, 0, 8),
                time: Calendar.strftime(row.inserted_at, "%d %b %H:%M"),
                n: row.attempt
              )}
            </span>
          </span>
          <a
            href={
              MishkaAutomationWeb.Run.Page.path(row.run_id, %{"step" => row.step_id, "tab" => "log"})
            }
            data-testid="step-log-open"
            class="text-[11px] font-bold text-(--pb-focus)"
          >
            {gettext("Open the log")}
          </a>
        </div>
      </div>
      <button
        :if={@more?}
        type="button"
        phx-click="more"
        phx-target={@myself}
        class="mt-2 h-8 w-full rounded-[9px] border border-(--pb-border) text-[11.5px] font-bold"
      >
        {gettext("Show more")}
      </button>
    </div>
    """
  end

  attr(:label, :string, required: true)
  attr(:value, :any, default: nil)

  defp number(assigns) do
    ~H"""
    <span class="rounded-[10px] border border-(--pb-border) bg-(--pb-float) px-1.5 py-2">
      <span class="block text-[13px] font-bold text-(--pb-ink)">{@value || "—"}</span>
      <span class="block text-[10px] font-semibold text-(--pb-text-hint)">{@label}</span>
    </span>
    """
  end

  defp dot(%{state: :succeeded, attempt: 1}), do: "bg-(--pb-success-solid)"
  defp dot(%{state: :succeeded}), do: "bg-(--pb-warning-solid-3)"
  defp dot(%{state: state}) when state in [:running, :waiting], do: "bg-(--pb-focus-from)"
  defp dot(_row), do: "bg-(--pb-danger-solid-2)"

  defp what(%{state: :succeeded, outcome: outcome}),
    do: gettext("Finished: {$outcome}", outcome: MishkaAutomation.PipeKind.name(outcome || "ok"))

  defp what(%{state: :failed, error: error}) when is_binary(error),
    do: gettext("Stopped: {$error}", error: Errors.readable(error))

  defp what(%{state: :running}), do: gettext("Running")

  defp what(%{state: :waiting, calculations: %{asks: true}}), do: waits(:human)

  defp what(%{state: :waiting, calculations: %{held: true}}),
    do: gettext("Waits for room in a budget")

  defp what(%{state: :waiting, type: type}) do
    case MishkaAutomation.Plugins.fetch(:step_types, type) do
      {:ok, module} -> waits(Plugins.values(module).kind)
      :error -> waits(nil)
    end
  end

  defp what(%{state: state}), do: to_string(state)

  defp waits(:human), do: gettext("Waits for a person")
  defp waits(_kind), do: gettext("Waits for its time")
end
