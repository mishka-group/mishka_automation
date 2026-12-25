# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Insights do
  @moduledoc """
  The workflow editor's card over its Audit (`builder:audit:insights`, registered by
  `MishkaAutomation.Hooks.BuilderAuditInsights`): what the workflow's own runs say about the
  draft, read when the Audit opens and again when a run of it ends (the builder's `audited`
  count, `MishkaAutomationWeb.Builder.Live`).

    * **Last runs**: of its last 20 runs outside the sandbox, how many finished, the share that went
      well, the usual and the slowest time (the workflow's `recent` calculation).
    * **Not taken lately**: the steps of the draft no one of those runs reached, so a branch that
      is never taken shows before it is trusted.
    * **Risks**: the steps that reach outside the app or cannot be taken back, read from the draft.

  A workflow that never ran shows only its risks. The card is where Automation's own AI model
  puts its analysis later; another extension adds its own card on the same event.

  The runs are read with `MishkaGervaz.Messages.assign_async/4` as the editor's actor: two reads,
  the workflow with its `recent` numbers and the step ids its last runs reached.
  """
  use Phoenix.LiveComponent
  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Builder.Helpers
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.{Run, StepRun}
  alias MishkaAutomationWeb.Builder.TriggerPart
  alias MishkaAutomationWeb.Workflow.Page

  @last 20

  @impl true
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(
        id: assigns.id,
        document: assigns[:document],
        workflow_id: get_in(assigns, [:ctx, :id]),
        actor: assigns[:current_user]
      )
      |> read_once(assigns[:audited] || 0)

    {:ok, new_socket}
  end

  defp read_once(%{assigns: %{runs: _read, audited: audited}} = socket, audited), do: socket

  defp read_once(socket, audited), do: socket |> assign(:audited, audited) |> read_runs()

  defp read_runs(%{assigns: %{workflow_id: id, actor: actor}} = socket) when is_binary(id) do
    MishkaGervaz.Messages.assign_async(socket, :runs, fn ->
      case runs(id, actor) do
        {:ok, runs} -> {:ok, %{runs: runs}}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  defp read_runs(socket), do: assign(socket, :runs, Phoenix.LiveView.AsyncResult.ok(nil))

  @doc """
  The last runs of the workflow `id` outside the sandbox as `actor` reads them: `recent` (the
  workflow's numbers of its last 20 runs) and `reached` (the ids of the steps those runs reached).
  """
  @spec runs(String.t(), map() | nil) :: {:ok, map()} | {:error, String.t()}
  def runs(id, actor) do
    with {:ok, workflow} <- Publishing.workflow(id, actor, [:recent]),
         {:ok, reached} <- reached(workflow, actor) do
      {:ok, %{recent: workflow.recent || %{}, reached: reached}}
    end
  end

  defp reached(workflow, actor) do
    runs =
      Run
      |> Ash.Query.filter(workflow_id == ^workflow.id and sandbox == false)
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.Query.limit(@last)
      |> Ash.Query.select([:id])

    with {:ok, runs} <- Ash.read(runs, actor: actor, tenant: workflow.site_id),
         ids = Enum.map(runs, & &1.id),
         {:ok, steps} <-
           StepRun
           |> Ash.Query.filter(run_id in ^ids)
           |> Ash.Query.select([:step_id])
           |> Ash.read(actor: actor, tenant: workflow.site_id) do
      {:ok, MapSet.new(steps, & &1.step_id)}
    else
      {:error, _refused} -> {:error, gettext("The runs of this workflow could not be read.")}
    end
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :risks, risks(assigns.document))

    ~H"""
    <section
      id={@id}
      class="rounded-[12px] border border-(--pb-border) bg-(--pb-subtle-2) px-3 py-2.5 text-[12px]"
      data-testid="automation-insights"
    >
      <h3 class="m-0 text-[11px] font-bold uppercase tracking-[0.04em] text-(--pb-text-muted-2)">
        {gettext("From its runs")}
      </h3>
      <.async_result :let={runs} assign={@runs}>
        <:loading>
          <div class="mt-2 h-[38px] animate-pulse rounded-[10px] bg-(--pb-fill)" aria-busy="true">
          </div>
        </:loading>
        <:failed :let={_reason}>
          <p class="m-0 mt-1.5 font-medium text-(--pb-danger)" data-testid="automation-insights-error">
            {gettext("The runs of this workflow could not be read.")}
          </p>
        </:failed>
        <.numbers recent={runs && runs.recent} />
        <.untaken :if={runs} names={untaken(@document, runs)} />
      </.async_result>
      <ul :if={@risks != []} class="m-0 mt-2 list-none p-0" data-testid="automation-insights-risks">
        <li :for={risk <- @risks} class="mt-1 font-medium text-(--pb-warning)">{risk}</li>
      </ul>
    </section>
    """
  end

  attr(:recent, :map, default: nil)

  defp numbers(%{recent: %{"finished" => finished}} = assigns)
       when is_integer(finished) and finished > 0 do
    ~H"""
    <p class="m-0 mt-1.5 font-medium text-(--pb-text-2)" data-testid="automation-insights-runs">
      {gettext(
        ".input {$n :number}\n.match $n\none {{Of its 1 finished run outside the sandbox, {$share} went well; it took {$usual}.}}\n* {{Of its last {$n} finished runs outside the sandbox, {$share} went well; usually {$usual}, the slowest {$slowest}.}}",
        n: @recent["finished"],
        share: Page.share(@recent),
        usual: Page.ms(@recent["usual_ms"]),
        slowest: Page.ms(@recent["slowest_ms"])
      )}
    </p>
    """
  end

  defp numbers(assigns) do
    ~H"""
    <p class="m-0 mt-1.5 font-medium text-(--pb-text-hint)" data-testid="automation-insights-runs">
      {gettext("It has not finished a run outside the sandbox yet.")}
    </p>
    """
  end

  attr(:names, :list, required: true)

  defp untaken(%{names: []} = assigns), do: ~H""

  defp untaken(assigns) do
    ~H"""
    <p class="m-0 mt-1.5 font-medium text-(--pb-text-2)" data-testid="automation-insights-untaken">
      {gettext("Not reached by its last runs: {$steps}.", steps: Enum.join(@names, ", "))}
    </p>
    """
  end

  @doc """
  The names of the steps of `document` that none of the last runs reached, when at least one run
  finished; at most five.
  """
  @spec untaken(map() | nil, map()) :: [String.t()]
  def untaken(%{nodes: nodes}, %{recent: %{"finished" => finished}, reached: reached})
      when is_integer(finished) and finished > 0 do
    nodes
    |> Enum.reject(&(trigger?(&1) or MapSet.member?(reached, Helpers.field(&1, :id))))
    |> Enum.map(&(Helpers.field(&1, :label) || Helpers.field(&1, :id)))
    |> Enum.take(5)
  end

  def untaken(_document, _runs), do: []

  @doc "The risks the draft carries, as sentences: steps that reach outside, steps that cannot be taken back."
  @spec risks(map() | nil) :: [String.t()]
  def risks(%{nodes: nodes}) do
    effects = nodes |> Enum.reject(&trigger?/1) |> Enum.map(&effect(Helpers.field(&1, :type)))
    outside = Enum.count(effects, &(&1 == :outside))
    permanent = Enum.count(effects, &(&1 == :permanent))

    [
      outside > 0 &&
        gettext(
          ".input {$count :number}\n.match $count\none {{One step reaches outside this app.}}\n* {{{$count} steps reach outside this app.}}",
          count: outside
        ),
      permanent > 0 &&
        gettext(
          ".input {$count :number}\n.match $count\none {{One step does what cannot be taken back.}}\n* {{{$count} steps do what cannot be taken back.}}",
          count: permanent
        )
    ]
    |> Enum.filter(&is_binary/1)
  end

  def risks(_document), do: []

  defp effect(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).effect
      :error -> nil
    end
  end

  defp trigger?(node), do: TriggerPart.trigger?(%{"type" => Helpers.field(node, :type)})
end
