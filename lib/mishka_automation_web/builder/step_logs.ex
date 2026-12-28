# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.StepLogs do
  @moduledoc """
  The Logs chip of a step (#33): what the step did in its latest runs, newest first, streamed, ten
  at a time with "Show more", and two numbers over them: how many finished well and the usual time.
  They count the first page, and a line says so once there are more. One read per page.
  """
  use Phoenix.LiveComponent
  alias MishkaAutomation.Engine.Errors
  alias MishkaAutomation.Plugins
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.{Run, StepRun, Workflow}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Run.{StepWords, Words}
  alias MishkaCmsCore.Localized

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
    |> assign(:counts, rows |> counts() |> Map.put(:of, if(more?, do: length(rows))))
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
           |> Ash.Query.calculate(:held, :boolean, open_wait(:budget))
           |> Ash.Query.calculate(:needs, :boolean, open_wait(:needs))
           |> Ash.Query.calculate(:called, :boolean, calls())
           |> Ash.Query.calculate(:outside, :boolean, open_wait(:outside))
           |> Ash.Query.calculate(:retried, :boolean, open_wait(:retry))
           |> Ash.Query.calculate(:over, :boolean, over())
           |> Ash.Query.load([:let_on?, run: [:number]])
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

  # Whether an open wait holds the step for `purpose` (room in a budget, a tool that is off, its next try), read with
  # the rows.
  defp open_wait(purpose) do
    Ash.Expr.expr(
      state in [:waiting, :failed] and
        exists(
          MishkaAutomation.Wait,
          run_id == parent(run_id) and step_id == parent(step_id) and purpose == ^purpose and
            visit == parent(visit) and state == :open
        )
    )
  end

  # Whether the step waits for the run of the workflow it runs, read with the rows.
  defp calls do
    Ash.Expr.expr(
      state == :waiting and
        exists(
          MishkaAutomation.Wait,
          run_id == parent(run_id) and step_id == parent(step_id) and kind == :subflow and
            visit == parent(visit) and state == :open
        )
    )
  end

  # Whether the row's run ended: a step still said to wait in it goes on no more.
  defp over, do: Ash.Expr.expr(run.state in [:failed, :cancelled])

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
      <div class="mb-2.5 grid grid-cols-2 gap-1.5 text-center">
        <.number label={gettext("Finished well")} value={"#{@counts.well}/#{@counts.finished}"} />
        <.number
          label={gettext("Usual time")}
          value={@counts.usual && gettext("{$s} s", s: @counts.usual)}
        />
        <span
          :if={@counts.of}
          data-testid="step-logs-of"
          class="col-span-2 text-[10.5px] font-medium text-(--pb-text-hint)"
        >
          {gettext("Of its latest {$n} tries.", n: @counts.of)}
        </span>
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
          <span class={["mt-1 size-2 flex-none rounded-full", dot(row, at(row, @step))]} />
          <span class="min-w-0 flex-1">
            <span class="block truncate text-[12px] font-bold text-(--pb-ink)">
              {what(row, at(row, @step))}
            </span>
            <span class="block text-[11px] font-medium text-(--pb-text-hint)">
              <.run_number run={row.run} />
              {gettext("{$time} · attempt {$n}",
                time: Localized.datetime(row.inserted_at, :MMMdHm),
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

  attr(:run, :any, required: true, doc: "the try's run, nil for one the reader may not open")

  defp run_number(%{run: %Run{}} = assigns) do
    ~H"""
    <a
      href={Routes.run_path(@run.id)}
      data-testid="step-log-run"
      class="font-bold text-(--pb-focus)"
    >{gettext("run {$number}", number: Words.number(@run))}</a> ·
    """
  end

  defp run_number(assigns), do: ~H""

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

  # Where the row stands, in the words every page says it (`StepWords`). Only the newest try of a
  # step has another one to come.
  defp at(%{calculations: facts} = row, step) do
    StepWords.at(row, %{
      over?: facts.over,
      asks?: facts.asks or (row.state == :waiting and kind(row.type) == :human),
      held?: facts.held,
      needs?: facts.needs,
      called?: facts.called,
      outside?: facts.outside,
      try: facts.retried && next_try(row, step)
    })
  end

  defp next_try(%{attempt: attempt}, step) do
    case get_in(step.data, ["retry", "max_attempts"]) do
      most when is_integer(most) and most > attempt -> {attempt + 1, most}
      _changed -> {attempt + 1, attempt + 1}
    end
  end

  defp kind(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind
      :error -> nil
    end
  end

  defp dot(%{state: :succeeded, held: held}, _at) when is_binary(held),
    do: "bg-(--pb-warning-solid-3)"

  defp dot(%{state: :succeeded, attempt: 1}, _at), do: "bg-(--pb-success-solid)"
  defp dot(%{state: :succeeded}, _at), do: "bg-(--pb-warning-solid-3)"

  defp dot(_row, at) do
    case StepWords.state(at) do
      going when going in [:run, :wait] -> "bg-(--pb-focus-from)"
      _ended -> "bg-(--pb-danger-solid-2)"
    end
  end

  defp what(%{state: :succeeded, held: held, let_on?: true}, _at) when is_binary(held),
    do: gettext("Went on, its checks still open: {$found}", found: held)

  defp what(%{state: :succeeded, held: held}, _at) when is_binary(held),
    do: gettext("Held by its checks: {$found}", found: held)

  defp what(%{state: :succeeded, outcome: outcome}, _at),
    do: gettext("Finished: {$outcome}", outcome: MishkaAutomation.PipeKind.name(outcome || "ok"))

  defp what(%{error: error}, :failed) when is_binary(error),
    do: gettext("Stopped: {$error}", error: Errors.readable(error))

  defp what(_row, :running), do: gettext("Running")
  defp what(row, at), do: StepWords.long(at) || to_string(row.state)
end
