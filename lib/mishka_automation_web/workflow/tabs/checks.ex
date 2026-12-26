# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Tabs.Checks do
  @moduledoc """
  The "Checks and evals" tab of One workflow (#56, #330): on the left the checks on its steps (the
  step, its checks, what happens when one fails, how often they passed;
  `MishkaAutomationWeb.Workflow.StepChecks`), each opening the page's drawer of its step, with "Add a
  check", which opens the builder on a step that has none; on the right its eval suite, each case with its
  newest result, Run it now and the way to the suite's own page. Both buttons rest while the workflow
  is archived, and say so. A part of `automation.workflow`'s
  `:tab` slot (`MishkaAutomation.Hooks.WorkflowPage`).

  The suite is `MishkaAutomationWeb.Workflow.Proof`'s, read off the paint and again as its cases and runs
  change; a workflow with no AI step has none. How often the checks passed, and the packs its steps
  use as the site has them, are read beside it.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Scope
  alias MishkaAutomation.Workflow.States
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Evals.{CaseDrawer, Words}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Workflow.{Proof, StepChecks}

  @impl true
  def update(%{heard: %{topic: "automation:eval_" <> _rest}}, socket), do: {:ok, read(socket)}
  def update(%{heard: _message}, socket), do: {:ok, socket}
  def update(%{changed: true}, socket), do: {:ok, read(socket)}
  def update(%{retry: _key}, socket), do: {:ok, read(socket)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(workflow: assigns.record, actor: assigns.context.actor)
      |> assign(checks: StepChecks.rows(assigns.record), bare: bare(assigns.record))
      |> read_once()

    {:ok, new_socket}
  end

  # Where "Add a check" opens the builder: the first AI step with no check, the first step for none.
  defp bare(workflow) do
    case StepChecks.item(workflow) do
      [%{done: false, href: href}] -> href
      _every_one_has -> Routes.builder_path(workflow.id)
    end
  end

  defp ai?(workflow), do: StepChecks.item(workflow) != []

  defp read_once(%{assigns: %{proof: _read}} = socket), do: socket
  defp read_once(socket), do: read(socket)

  defp read(%{assigns: %{workflow: workflow, actor: actor}} = socket) do
    counted? = socket.assigns.checks != []

    MishkaGervaz.Messages.assign_async(socket, [:proof, :rates, :packs], fn ->
      suite = Proof.suite(workflow, actor)

      {:ok,
       %{
         proof: %{
           suite: suite,
           cases: Proof.cases(suite, actor),
           may?: suite != nil and Ash.can?({suite, :configure}, actor, tenant: suite.site_id)
         },
         rates: if(counted?, do: StepChecks.rates(workflow, actor), else: %{}),
         packs: StepChecks.packs(workflow)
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

      {:error, refused} ->
        MishkaGervaz.Toast.send_toast(:error, States.message(refused))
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
            </h2>
            <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
              {gettext("A check runs right after its step, on every run.")}
            </div>
          </div>
          <Components.action_button
            icon="plus"
            why={WorkflowParts.rests(@workflow)}
            href={@bare}
            class={Components.wide_only()}
            data-testid="checks-add"
          >
            {gettext("Add a check")}
          </Components.action_button>
        </div>
        <div class="overflow-x-auto">
          <div class="sm:min-w-[520px]">
            <div class={[
              "grid items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
              grid()
            ]}>
              <span>{gettext("Step")}</span>
              <span>{gettext("Checks")}</span>
              <span class="max-sm:hidden">{gettext("When one fails")}</span>
              <span class="text-right">{gettext("Pass")}</span>
            </div>
            <button
              :for={row <- StepChecks.rows(@workflow, @packs.result)}
              type="button"
              phx-click="open_step"
              phx-value-step={row.id}
              class={[
                "mk-row grid w-full cursor-pointer items-center gap-3 border-0 border-b border-solid border-[#f0efea] bg-white px-5 py-[13px] text-left text-[#1b1a18]",
                grid()
              ]}
              data-testid="checks-row"
              data-step={row.id}
            >
              <span class="text-[12.5px] font-bold text-[#17161a]">{row.step}</span>
              <span class="flex flex-wrap gap-[5px]">
                <span
                  :for={check <- row.checks}
                  class="inline-flex items-center whitespace-nowrap rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-[3px] text-[10.5px] font-semibold text-[#3a382f]"
                >
                  {check.title}
                </span>
              </span>
              <span class="text-xs font-medium text-[#6f6d68] max-sm:hidden">{row.fail}</span>
              <.rate share={share(@rates, row.id)} read?={@rates.ok?} />
            </button>
          </div>
        </div>
        <div
          :if={@checks == []}
          class="flex flex-col items-center gap-1 px-5 py-7 text-center"
          data-testid="checks-none"
        >
          <div class="text-[13.5px] font-bold text-[#17161a]">{gettext("No step has a check")}</div>
          <div class="text-xs font-medium text-[#6f6d68]">
            {if ai?(@workflow),
              do:
                gettext(
                  "What its AI steps make goes on unread. With a check, it goes on only when the check passes."
                ),
              else: gettext("It has no AI step and no outside action, so nothing needs one.")}
          </div>
        </div>
      </section>

      <.suite proof={@proof} myself={@myself} />
    </div>
    """
  end

  attr(:share, :integer, default: nil)
  attr(:read?, :boolean, required: true)

  defp rate(assigns) do
    ~H"""
    <span
      class={[
        "text-right text-[13px] font-semibold tracking-[-0.02em]",
        Components.space_font(),
        (@share && @share < 90 && "text-[#a23a52]") || "text-[#17161a]"
      ]}
      title={@read? && is_nil(@share) && gettext("No run has read it yet.")}
      data-testid="checks-rate"
    >
      {if @share, do: gettext("{$share}%", share: @share), else: "–"}
    </span>
    """
  end

  defp share(%{ok?: true, result: rates}, id), do: StepChecks.share(rates[id])
  defp share(_reading, _id), do: nil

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
          why={Words.cannot(@suite)}
          phx-click="run_suite"
          phx-target={@myself}
          phx-disable-with={gettext("Starting…")}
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

  defp grid,
    do:
      "grid-cols-[1.2fr_1.4fr_44px] sm:grid-cols-[minmax(0,1fr)_minmax(0,1.6fr)_minmax(0,1fr)_54px]"
end
