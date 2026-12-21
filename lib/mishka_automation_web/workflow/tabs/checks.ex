# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Tabs.Checks do
  @moduledoc """
  The "Checks and evals" tab of One workflow (#56): on the left the checks on its steps (the step,
  its checks, what happens when one fails, how often they pass) with "Add a check", which opens
  the builder where a check is added to a step; on the right its eval suite, each case with its
  result. A part of `automation.workflow`'s `:tab` slot (`MishkaAutomation.Hooks.WorkflowPage`).

  Automation records no check and no eval suite yet, so both come from
  `MishkaAutomationWeb.Workflow.Sample`, which follows the design's rule from the workflow's
  steps: a workflow with no AI step has no eval suite.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Workflow.{Page, Sample}

  @impl true
  def update(%{heard: _message}, socket), do: {:ok, socket}
  def update(%{changed: true}, socket), do: {:ok, socket}
  def update(%{retry: _key}, socket), do: {:ok, socket}

  def update(assigns, socket) do
    lane = Page.lane(assigns.record)

    new_socket =
      assign(socket,
        workflow: assigns.record,
        checks: Sample.checks(lane),
        suite: Sample.suite(assigns.record, lane)
      )

    {:ok, new_socket}
  end

  # TODO: run the workflow's eval suite once eval suites exist, with its progress live on the tab
  @impl true
  def handle_event("run_suite", _params, socket) do
    MishkaGervaz.Toast.send_toast(
      :info,
      gettext("Eval cases are samples for now, so there is nothing to run yet.")
    )

    {:noreply, socket}
  end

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

      <section class="overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]">
        <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-4 pb-3">
          <div>
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("Its eval suite")}
              <Components.sample_chip :if={@suite} title={Sample.why()} testid="suite-sample" />
            </h2>
            <div class="mt-[3px] text-xs font-medium text-[#6f6d68]" data-testid="checks-suite-sub">
              {suite_sub(@suite, @workflow)}
            </div>
          </div>
          <Components.action_button
            :if={@suite}
            icon="beaker"
            phx-click="run_suite"
            phx-target={@myself}
            data-testid="checks-run-suite"
          >
            {gettext("Run it now")}
          </Components.action_button>
        </div>
        <div
          :for={item <- (@suite && @suite.cases) || []}
          class="flex items-center gap-2.5 border-t border-[#f0efea] px-5 py-[9px]"
          data-testid="checks-case"
        >
          <span class={[
            "flex h-[18px] w-[18px] flex-none items-center justify-center rounded-full text-white",
            (item.ok? && "bg-[#1f9d6b]") || "bg-[#c8546d]"
          ]}>
            <Components.glyph name={(item.ok? && "check") || "x"} size={10} stroke="3" />
          </span>
          <span class="flex-auto text-[12.5px] font-semibold text-[#17161a]">{item.name}</span>
          <span class="text-[11.5px] font-medium text-[#6f6d68]">
            {(item.ok? && gettext("passed")) || gettext("failed")}
          </span>
        </div>
        <div
          :if={is_nil(@suite)}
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
            navigate={Sample.suite_path(@workflow)}
            class="text-xs font-extrabold whitespace-nowrap text-[#4f4bcc] no-underline"
            data-testid="checks-open-suite"
          >
            {gettext("Open the suite")}
          </.link>
        </div>
      </section>
    </div>
    """
  end

  defp grid, do: "grid-cols-[minmax(0,1fr)_minmax(0,1.6fr)_minmax(0,1fr)_54px]"

  defp low?(rate), do: rate |> Integer.parse() |> elem(0) < 90

  defp suite_sub(nil, _workflow), do: gettext("Proof that its AI parts still work.")

  defp suite_sub(%{run?: false, total: total}, _workflow),
    do: gettext("{$total} cases, not run yet.", total: total)

  defp suite_sub(%{passed: passed, total: total}, %{live_version: %{number: number}}),
    do:
      gettext("{$passed} of {$total} cases pass. Last run: when v{$n} was published.",
        passed: passed,
        total: total,
        n: number
      )

  defp suite_sub(%{passed: passed, total: total}, _workflow),
    do: gettext("{$passed} of {$total} cases pass.", passed: passed, total: total)
end
