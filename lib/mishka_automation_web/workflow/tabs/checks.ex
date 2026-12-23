# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Tabs.Checks do
  @moduledoc """
  The "Checks and evals" tab of One workflow (#56, #330): on the left the checks on its steps (the
  step, its checks, what happens when one fails, how often they pass) with "Add a check", which opens
  the builder where a check is added to a step; on the right its eval suite, each case with its
  newest result, Run it now and the way to the suite's own page. A part of `automation.workflow`'s
  `:tab` slot (`MishkaAutomation.Hooks.WorkflowPage`).

  The suite is `MishkaAutomationWeb.Workflow.Proof`'s, read off the paint and again as its cases and runs
  change; a workflow with no AI step has none. Automation records no check on a step yet, so those
  come from `MishkaAutomationWeb.Workflow.Sample`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Scope
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Evals.{CaseDrawer, Words}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Workflow.{Page, Proof, Sample}

  @impl true
  def update(%{heard: %{topic: "automation:eval_" <> _rest}}, socket), do: {:ok, read(socket)}
  def update(%{heard: _message}, socket), do: {:ok, socket}
  def update(%{changed: true}, socket), do: {:ok, read(socket)}
  def update(%{retry: _key}, socket), do: {:ok, read(socket)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(workflow: assigns.record, actor: assigns.context.actor)
      |> assign(checks: assigns.record |> Page.lane() |> Sample.checks())
      |> read_once()

    {:ok, new_socket}
  end

  defp read_once(%{assigns: %{proof: _read}} = socket), do: socket
  defp read_once(socket), do: read(socket)

  defp read(%{assigns: %{workflow: workflow, actor: actor}} = socket) do
    MishkaGervaz.Messages.assign_async(socket, :proof, fn ->
      suite = Proof.suite(workflow, actor)

      {:ok,
       %{
         proof: %{
           suite: suite,
           cases: Proof.cases(suite, actor),
           may?: suite != nil and Ash.can?({suite, :configure}, actor, tenant: suite.site_id)
         }
       }}
    end)
  end

  @impl true
  def handle_event(
        "run_suite",
        _params,
        %{assigns: %{proof: %{result: %{suite: suite}}}} = socket
      )
      when not is_nil(suite) do
    case Scope.update(suite, :ask, %{}, socket.assigns.actor) do
      {:ok, _asked} ->
        MishkaGervaz.Toast.send_toast(:ok, gettext("It runs now. Its result shows here."))

      {:error, _refused} ->
        MishkaGervaz.Toast.send_toast(:error, gettext("It could not start. Try again."))
    end

    {:noreply, read(socket)}
  end

  def handle_event("run_suite", _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <div
      class="grid grid-cols-1 items-start gap-4 lg:grid-cols-[minmax(0,1.3fr)_minmax(0,1fr)]"
      data-testid="workflow-checks"
    >
      <section class="overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]">
        <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-4 pb-3">
          <div>
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("Checks on its steps")}
              <Components.sample_chip
                :if={@checks != []}
                title={Sample.why()}
                testid="checks-sample"
              />
            </h2>
            <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
              {gettext("A check runs right after its step, on every run.")}
            </div>
          </div>
          <Components.action_button
            icon="plus"
            href={Routes.builder_path(@workflow.id)}
            class={Components.wide_only()}
            data-testid="checks-add"
          >
            {gettext("Add a check")}
          </Components.action_button>
        </div>
        <div class="overflow-x-auto">
          <div class="min-w-[520px]">
            <div class={[
              "grid items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
              grid()
            ]}>
              <span>{gettext("Step")}</span>
              <span>{gettext("Checks")}</span>
              <span>{gettext("When one fails")}</span>
              <span class="text-right">{gettext("Pass")}</span>
            </div>
            <div
              :for={row <- @checks}
              class={["grid items-center gap-3 border-b border-[#f0efea] px-5 py-[13px]", grid()]}
              data-testid="checks-row"
            >
              <span class="text-[12.5px] font-bold text-[#17161a]">{row.step}</span>
              <span class="flex flex-wrap gap-[5px]">
                <span
                  :for={check <- row.checks}
                  class="inline-flex items-center whitespace-nowrap rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-[3px] text-[10.5px] font-semibold text-[#3a382f]"
                >
                  {check}
                </span>
              </span>
              <span class="text-xs font-medium text-[#6f6d68]">{row.fail}</span>
              <span class={[
                "text-right text-[13px] font-semibold tracking-[-0.02em]",
                Components.space_font(),
                (low?(row.rate) && "text-[#a23a52]") || "text-[#17161a]"
              ]}>
                {row.rate}
              </span>
            </div>
          </div>
        </div>
        <div
          :if={@checks == []}
          class="flex flex-col items-center gap-1 px-5 py-7 text-center"
          data-testid="checks-none"
        >
          <div class="text-[13.5px] font-bold text-[#17161a]">{gettext("No step has a check")}</div>
          <div class="text-xs font-medium text-[#6f6d68]">
            {gettext("It has no AI step and no outside action, so nothing needs one.")}
          </div>
        </div>
      </section>

      <.suite proof={@proof} myself={@myself} />
    </div>
    """
  end

  attr(:proof, :map, required: true)
  attr(:myself, :any, required: true)

  defp suite(assigns) do
    found = assigns.proof.result || %{suite: nil, cases: [], may?: false}

    assigns =
      assigns
      |> assign(found)
      |> assign(:reading?, not assigns.proof.ok? and is_nil(assigns.proof.failed))
      |> assign(:failed?, not assigns.proof.ok? and not is_nil(assigns.proof.failed))
      |> assign(:running, running(found.suite))

    ~H"""
    <section
      class="overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid="checks-suite"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-4 pb-3">
        <div class="min-w-0 flex-[1_1_180px]">
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Its eval suite")}
          </h2>
          <div class="mt-[3px] text-xs font-medium text-[#6f6d68]" data-testid="checks-suite-sub">
            {Proof.line(@suite, ran(@suite))}
          </div>
        </div>
        <Components.action_button
          :if={@suite && @suite.cases_count > 0 && @may?}
          icon="beaker"
          phx-click="run_suite"
          phx-target={@myself}
          phx-disable-with={gettext("Starting…")}
          disabled={@running != nil or @suite.asked_at != nil}
          data-testid="checks-run-suite"
        >
          {(@running && gettext("Running…")) || gettext("Run it now")}
        </Components.action_button>
      </div>
      <div :if={@running} class="px-5 pb-3" data-testid="checks-suite-progress">
        <div
          role="progressbar"
          aria-label={gettext("Cases that ran")}
          aria-valuemin="0"
          aria-valuemax={@running.cases}
          aria-valuenow={@running.done}
          class="h-1.5 overflow-hidden rounded bg-[#e4e2f7]"
        >
          <div class="h-full rounded bg-[#6d69e6]" style={"width: #{share(@running)}%"}></div>
        </div>
        <div class="mt-1.5 text-xs font-medium text-[#6f6d68]">{Words.result(@running)}</div>
      </div>
      <div :if={@reading?} class="mk-late flex flex-col gap-1 px-5 pb-4">
        <span :for={_ <- 1..4} class="mk-skel h-8 rounded-lg"></span>
      </div>
      <div
        :if={@failed?}
        class="border-t border-[#f0efea] px-5 py-7 text-center text-xs font-medium text-[#6f6d68]"
        role="alert"
        data-testid="checks-suite-failed"
      >
        {gettext("Its eval suite could not be read. Open the tab again.")}
      </div>
      <.link
        :for={{kase, {mark, said}} <- standing(@suite, @cases)}
        navigate={Routes.eval_suite_path(@suite.id) <> "?case=" <> kase.id}
        class="mk-row flex items-center gap-2.5 border-t border-[#f0efea] px-5 py-[9px] no-underline"
        data-testid="checks-case"
        data-state={mark}
      >
        <CaseDrawer.mark status={mark} />
        <span class="min-w-0 flex-auto text-[12.5px] font-semibold text-[#17161a] [overflow-wrap:anywhere]">
          {kase.name}
        </span>
        <span class="flex-none text-[11.5px] font-medium text-[#6f6d68]">{said}</span>
      </.link>
      <div
        :if={@proof.ok? and is_nil(@suite)}
        class="flex flex-col items-center gap-1 border-t border-[#f0efea] px-5 py-7 text-center"
        data-testid="checks-no-suite"
      >
        <div class="text-[13.5px] font-bold text-[#17161a]">{gettext("No eval suite")}</div>
        <div class="text-xs font-medium text-[#6f6d68]">
          {gettext("It has no AI part, so there is nothing to prove with cases.")}
        </div>
      </div>
      <div :if={@suite} class="border-t border-[#f0efea] px-5 py-3">
        <.link
          navigate={Routes.eval_suite_path(@suite.id)}
          class="text-xs font-extrabold whitespace-nowrap text-[#4f4bcc] no-underline"
          data-testid="checks-open-suite"
        >
          {gettext("Open the suite")}
        </.link>
      </div>
    </section>
    """
  end

  defp standing(nil, _cases), do: []
  defp standing(suite, cases), do: Enum.map(cases, &{&1, Proof.stands(suite, &1)})

  defp running(%{current_run: %{} = run}), do: run
  defp running(_suite), do: nil

  defp share(%{cases: 0}), do: 0
  defp share(run), do: div(run.done * 100, run.cases)

  defp ran(%{last_run: %{finished_at: at}}) when not is_nil(at), do: WorkflowParts.ago(at)
  defp ran(_not_yet), do: ""

  defp grid, do: "grid-cols-[minmax(0,1fr)_minmax(0,1.6fr)_minmax(0,1fr)_54px]"

  defp low?(rate), do: rate |> Integer.parse() |> elem(0) < 90
end
