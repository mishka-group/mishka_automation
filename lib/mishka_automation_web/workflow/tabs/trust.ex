# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Tabs.Trust do
  @moduledoc """
  The Trust tab of One workflow (#56, #168): its level with its rule, "Lower it" and "Ask to go
  up", the four levels with the current one marked, the evidence for the next level with the
  groups that have a level of their own (`group_levels/1`), its open request to go up, what each
  kind of step does at each level (the engine's own rule, `MishkaAutomationWeb.Trust.Rules`), and
  its own level history. Its Budget card (#266) reads `MishkaAutomation.Spend.Page.workflow_month/2`
  after the tab opened: what it spent of its own month budget, else of its day one, and what the budget says of one run,
  of its limit and of its warning line; "Change" opens the budget form of Trust and budgets for
  this workflow (#267), and rests while it is archived.

  The request and the history are the Trust page's own gervaz tables kept to this workflow (the
  hidden `workflow` filter of `MishkaAutomation.Resources.Fragments.LevelRequestTable` and
  `MishkaAutomation.Resources.Fragments.LevelChangeTable`), so they read a page at a time and
  follow their changes live. Pressing the request opens the same panel as on the Trust page
  (`MishkaAutomationWeb.Trust.Decide`, attached by the workflow page).

  "Lower it" is the page's (`lower`): a window with the new level and why; at level 1 it only
  says so. "Ask to go up" is the page's too (`raise`): the window that asks a person who may
  raise it, when the rule holds, else what is missing in a toast. "Raise anyway" beside it is the
  page's window too (`raise_anyway`, `MishkaAutomationWeb.Workflow.RaiseWindow`): for a master and the
  site's owner, while the rule does not hold and no request is open, and it rests while the workflow is
  failing. A publisher who is neither reads who may. Under the level stands the rule it goes by, its site's
  or its own, with the page's window to set it (`own_rule`, `own_rule_site`,
  `MishkaAutomationWeb.Workflow.RuleWindow`, its test ids there). The evidence is measured from
  its runs (`MishkaAutomationWeb.Workflow.Page.evidence/1`). Under it, read after the tab opened,
  how many of the changes its tools made the CMS verified (`MishkaAutomation.Receipts.counts/2`, one
  query, #84), only for a workflow that left a receipt, and how the checks on its steps went
  (`MishkaAutomationWeb.Workflow.StepChecks.month/2`, one more, none without a check, #337): both are
  there to read, and move no level.

  The words of a level history entry (`entry_title/1`, `entry_note/2`, `entry_dot/1`) are
  `MishkaAutomationWeb.Trust.History`'s, shared with the builder's Level drawer
  (`MishkaAutomationWeb.Builder.RunLog.Level`).

  ## Test ids

  `workflow-trust`, `trust-level`, `trust-level-until` (while a raise runs), `trust-lower`, `trust-raise`, `trust-raise-anyway`,
  `trust-raise-anyway-who` (who may, for a person who may not), `trust-ladder-<n>`,
  `trust-evidence`, `trust-checks`, `trust-check`, `trust-receipts`, `trust-step-checks`, `trust-group-levels`, `workflow-trust-requests`
  (the request table), `workflow-trust-matrix` (with `trust-cell` each, `data-current` on the
  workflow's level), `workflow-trust-budget` (`trust-change-budget`, `trust-budget-used`,
  `trust-budget-of`, `trust-budget-bar`, `trust-budget-uncounted`, and its lines
  `trust-budget-run`, `trust-budget-reached`, `trust-budget-projected`, `trust-budget-warn`),
  `workflow-trust-history` (the history table).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomation.Workflow.{Readable, Trust}
  alias MishkaAutomationWeb.{Components, Design}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Trust.Budgets.{Cells, Form}
  alias MishkaAutomationWeb.Trust.{History, Parts, Rules, When}
  alias MishkaAutomationWeb.Workflow.{Page, RaiseWindow, RuleWindow, StepChecks}
  alias MishkaCmsCoreWeb.Live.Admin.Panel

  @impl true
  def update(%{heard: _message}, socket), do: {:ok, socket}
  def update(%{changed: true}, socket), do: {:ok, read_budget(socket)}
  def update(%{retry: "budget"}, socket), do: {:ok, read_budget(socket)}
  def update(%{retry: _key}, socket), do: {:ok, socket}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(workflow: assigns.record, context: assigns.context)
      |> assign_new(:kinds, fn -> Rules.kinds() end)
      |> read_once()

    {:ok, new_socket}
  end

  defp read_once(%{assigns: %{budget: _read}} = socket), do: socket
  defp read_once(socket), do: socket |> read_budget() |> read_receipts() |> read_checks()

  defp read_checks(%{assigns: %{workflow: workflow, context: %{actor: actor}}} = socket) do
    MishkaGervaz.Messages.assign_async(socket, :step_checks, fn ->
      {:ok, %{step_checks: StepChecks.month(workflow, actor)}}
    end)
  end

  defp read_receipts(%{assigns: %{workflow: workflow, context: %{actor: actor}}} = socket) do
    MishkaGervaz.Messages.assign_async(socket, :receipts, fn ->
      {:ok, %{receipts: MishkaAutomation.Receipts.counts(workflow, actor)}}
    end)
  end

  defp read_budget(%{assigns: %{workflow: workflow, context: %{actor: actor}}} = socket) do
    MishkaGervaz.Messages.assign_async(socket, :budget, fn ->
      with {:ok, month} <- SpendPage.workflow_month(workflow, actor),
           do: {:ok, %{budget: month}}
    end)
  end

  defp receipts_line(%{verified: 0, failed: 0, open: 0}), do: nil

  defp receipts_line(%{verified: verified, failed: failed, open: open}) do
    gettext(
      ".input {$all :number}\n.match $all\none {{The CMS checked the change its tools made in the last 30 days: {$verified} verified, {$failed} failed, {$open} not fully verified.}}\n* {{The CMS checked {$all} changes its tools made in the last 30 days: {$verified} verified, {$failed} failed, {$open} not fully verified.}}",
      all: verified + failed + open,
      verified: verified,
      failed: failed,
      open: open
    )
  end

  defp checks_line(%{asked: 0}), do: nil

  defp checks_line(%{asked: asked, failed: failed, unknown: unknown}) do
    gettext(
      ".input {$all :number}\n.match $all\none {{The checks on its steps answered once in the last 30 days: {$passed} passed, {$failed} failed, {$unknown} unknown.}}\n* {{The checks on its steps answered {$all} times in the last 30 days: {$passed} passed, {$failed} failed, {$unknown} unknown.}}",
      all: asked,
      passed: asked - failed - unknown,
      failed: failed,
      unknown: unknown
    )
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        may?: MishkaAutomation.Hooks.WorkflowPage.publisher?(assigns.context),
        evidence: Page.evidence(assigns.workflow),
        anyway: RaiseWindow.offer(assigns.workflow, assigns.context.actor),
        group_levels: group_levels(assigns.workflow)
      )

    ~H"""
    <div
      class="grid grid-cols-1 items-start gap-4 lg:grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)]"
      data-testid="workflow-trust"
    >
      <div class="flex min-w-0 flex-col gap-4">
        <section class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]">
          <div class="flex flex-wrap items-center justify-between gap-2.5">
            <div>
              <h2
                class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}
                data-testid="trust-level"
              >
                {gettext("Level {$n}: {$rule}",
                  n: @workflow.level,
                  rule: Design.level(@workflow.level).rule
                )}
              </h2>
              <div
                :if={@workflow.level_until}
                class="mt-[3px] text-[12.5px] font-semibold text-[#3a382f]"
                data-testid="trust-level-until"
              >
                {gettext("It has this level {$until}. Then it drops one level by itself.",
                  until: When.until(@workflow.level_until, @workflow.site_id)
                )}
              </div>
              <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
                {gettext(
                  "A workflow earns the next level with good runs. A person says yes to going up. Going down is instant."
                )}
              </div>
            </div>
            <div class="flex flex-wrap gap-2">
              <Components.action_button
                :if={@may?}
                why={WorkflowParts.rests(@workflow)}
                phx-click="lower"
                data-testid="trust-lower"
              >
                {gettext("Lower it")}
              </Components.action_button>
              <Components.action_button
                :if={@may?}
                variant={:primary}
                phx-click="raise"
                class={!@evidence.ask? && "opacity-50"}
                title={Page.why_not(@evidence)}
                data-testid="trust-raise"
                data-ready={to_string(@evidence.ask?)}
              >
                {gettext("Ask to go up")}
              </Components.action_button>
              <Components.action_button
                :if={@anyway in [:open, :failing]}
                variant={:danger_outline}
                why={@anyway == :failing && Trust.failing_text()}
                phx-click="raise_anyway"
                data-testid="trust-raise-anyway"
              >
                {gettext("Raise anyway")}
              </Components.action_button>
            </div>
          </div>
          <p
            :if={@may? and @anyway == :others}
            class="m-0 mt-2 text-xs font-medium text-[#6f6d68]"
            data-testid="trust-raise-anyway-who"
          >
            {gettext("Only a master or the site's owner may raise it before its rule is met.")}
          </p>
          <div class="mt-3.5 grid grid-cols-2 gap-2 sm:grid-cols-4">
            <div
              :for={level <- Design.levels()}
              class={[
                "rounded-[13px] border px-[11px] py-2.5",
                level == @workflow.level && "border-[#5b57d6] bg-[#faf9ff]",
                level < @workflow.level && "border-[#ecebe6] bg-[#f7f6f3]",
                level > @workflow.level && "border-[#ecebe6] bg-white"
              ]}
              data-testid={"trust-ladder-#{level}"}
              data-current={to_string(level == @workflow.level)}
            >
              <div class={[
                "text-[13.5px] font-semibold",
                Components.space_font(),
                level == @workflow.level && "text-[#4f4bcc]",
                level != @workflow.level && "text-[#17161a]"
              ]}>
                {Design.level(level).label}
              </div>
              <div class="mt-0.5 text-[11px] font-medium leading-[1.4] text-[#6f6d68]">
                {Design.level(level).rule}
              </div>
              <div
                class="mt-1.5 text-[11px] font-medium leading-[1.45] text-[#8a877f]"
                data-testid="trust-ladder-example"
              >
                {Design.level(level).example}
              </div>
            </div>
          </div>
          <div
            class={[
              "mt-3.5 rounded-xl border px-3 py-2.5 text-[12.5px] font-semibold leading-[1.55]",
              evidence_class(@evidence.tone)
            ]}
            data-testid="trust-evidence"
            data-tone={@evidence.tone}
          >
            <p class="m-0 flex items-start gap-2">
              <Components.glyph
                :if={@evidence.checks != []}
                name={if @evidence.tone == :bad, do: "warn", else: "info"}
                size={15}
                class="mt-[3px] flex-none"
              />
              <span>{@evidence.text}</span>
            </p>
            <ul
              :if={@evidence.checks != []}
              class="m-0 mt-2 flex list-none flex-col gap-1.5 p-0 pl-[23px]"
              data-testid="trust-checks"
            >
              <li
                :for={check <- @evidence.checks}
                class="flex items-start gap-2 font-medium text-[#3a382f]"
                data-testid="trust-check"
                data-met={to_string(check.met?)}
              >
                <span class={[
                  "mt-[3px] flex h-4 w-4 flex-none items-center justify-center rounded-full",
                  check.met? && "bg-[#e9f6ef] text-[#177a53]",
                  !check.met? && "bg-[#fbeef1] text-[#a23a52]"
                ]}>
                  <Components.glyph
                    name={if check.met?, do: "check", else: "x"}
                    size={11}
                    stroke="2.4"
                  />
                </span>
                <span>{check.text}</span>
              </li>
            </ul>
          </div>
          <p
            :if={line = @receipts.ok? && receipts_line(@receipts.result)}
            class="m-0 mt-2.5 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]"
            data-testid="trust-receipts"
          >
            {line}
          </p>
          <p
            :if={line = @step_checks.ok? && checks_line(@step_checks.result)}
            class="m-0 mt-2.5 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]"
            data-testid="trust-step-checks"
          >
            {line}
          </p>
          <div :if={@group_levels != []} class="mt-3.5" data-testid="trust-group-levels">
            <div class="text-[11px] font-bold text-[#6f6d68]">
              {gettext("Groups with their own level")}
            </div>
            <ul class="m-0 mt-1.5 flex list-none flex-wrap gap-1.5 p-0">
              <li
                :for={{name, level} <- @group_levels}
                class="rounded-lg border border-[#ecebe6] bg-[#f7f6f3] px-2.5 py-1 text-xs font-semibold text-[#3a382f]"
                data-testid="trust-group-level"
              >
                {gettext("{$group} · level {$n}", group: name, n: level)}
              </li>
            </ul>
          </div>
        </section>

        <RuleWindow.card workflow={@workflow} may?={@may?} />

        <section
          class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
          data-testid="workflow-trust-request"
        >
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Its request to go up")}
          </h2>
          <div class="mt-[3px] mb-3 text-xs font-medium text-[#6f6d68]">
            {gettext("Press it to read what was measured, check what is needed and decide.")}
          </div>
          <.live_component
            module={MishkaGervaz.Table.Web.Live}
            id="workflow-trust-requests"
            resource={MishkaAutomation.Wait}
            current_user={@context.actor}
            fixed_filters={%{workflow: @workflow.id}}
          />
        </section>

        <section
          class="overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
          data-testid="workflow-trust-matrix"
        >
          <div class="px-5 pt-4 pb-3">
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("What runs alone, and what waits")}
            </h2>
            <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
              {gettext(
                "Decided by the engine for each step at its level. A step can be stricter, never looser."
              )}
            </div>
          </div>
          <div class="overflow-x-auto">
            <table class="w-full min-w-[560px] border-collapse text-left">
              <thead>
                <tr class="border-y border-[#f0efea] bg-[#faf9f6] text-xs font-semibold text-[#5c5a54]">
                  <th class="px-5 py-2.5 font-semibold">{gettext("Kind of step")}</th>
                  <th
                    :for={level <- Design.levels()}
                    class={["px-2 py-2.5 font-semibold", level == @workflow.level && "text-[#4f4bcc]"]}
                  >
                    {gettext("Level {$n}", n: level)}
                  </th>
                </tr>
              </thead>
              <tbody>
                <tr :for={kind <- @kinds} class="border-b border-[#f0efea]">
                  <td class="px-5 py-2.5 text-[12.5px] font-bold text-[#17161a]">{kind.name}</td>
                  <td :for={{cell, index} <- Enum.with_index(kind.cells, 1)} class="px-2 py-2.5">
                    <span
                      class={[
                        "inline-flex whitespace-nowrap rounded-[20px] border px-2.5 py-1 text-[10.5px] font-bold",
                        matrix_class(cell),
                        (index == @workflow.level && "border-[#c9c5f2]") || "border-transparent"
                      ]}
                      title={Parts.cell_title(cell)}
                      data-testid="trust-cell"
                      data-current={to_string(index == @workflow.level)}
                    >
                      {Parts.cell_word(cell)}
                    </span>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
      </div>

      <div class="flex min-w-0 flex-col gap-4">
        <section
          class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
          data-testid="workflow-trust-budget"
        >
          <div class="flex items-center justify-between gap-2.5">
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("Budget")}
            </h2>
            <Components.action_button
              why={WorkflowParts.rests(@workflow)}
              navigate={Form.path(workflows: [@workflow.id])}
              data-testid="trust-change-budget"
            >
              {gettext("Change")}
            </Components.action_button>
          </div>
          <Panel.panel
            :let={month}
            async={@budget}
            key={:budget}
            error={gettext("Its budget could not be read.")}
            class="mt-3"
          >
            <.budget month={month} />
          </Panel.panel>
        </section>

        <section
          class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
          data-testid="workflow-trust-history-block"
        >
          <h2 class={["m-0 mb-3 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Level history")}
          </h2>
          <.live_component
            module={MishkaGervaz.Table.Web.Live}
            id="workflow-trust-history"
            resource={MishkaAutomation.LevelChange}
            current_user={@context.actor}
            view={:one_workflow}
            fixed_filters={%{workflow: @workflow.id}}
          />
        </section>
      </div>
    </div>
    """
  end

  attr(:month, :map, required: true, doc: "`MishkaAutomation.Spend.Page.workflow_month/2`")

  defp budget(assigns) do
    ~H"""
    <div class="flex items-baseline gap-2">
      <span
        class={["text-[26px] font-semibold text-[#17161a]", Components.space_font()]}
        title={Words.title(@month.unpriced_calls)}
        data-testid="trust-budget-used"
      >
        {Words.cost(@month.spent, @month.unpriced_calls)}
      </span>
      <span class="text-[13px] font-semibold text-[#5c5a54]" data-testid="trust-budget-of">
        {of_period(@month.cap, @month.period)}
      </span>
    </div>
    <div
      :if={@month.cap}
      class="mt-2.5 h-2.5 overflow-hidden rounded-md bg-[#eceae4]"
      data-testid="trust-budget-bar"
    >
      <div
        class={["h-full rounded-md", (@month.pct >= 90 && "bg-[#e0a23a]") || "bg-[#5b57d6]"]}
        style={"width: #{@month.pct}%"}
      >
      </div>
    </div>
    <p
      :if={@month.budget && @month.unpriced_calls > 0}
      class="m-0 mt-2.5 text-xs font-semibold leading-[1.5] text-[#8a5a00]"
      data-testid="trust-budget-uncounted"
    >
      {Cells.uncounted(@month.unpriced_calls)}
    </p>
    <dl class="m-0 mt-3 flex flex-col">
      <div
        :for={{testid, label, value} <- budget_lines(@month)}
        class="flex items-baseline justify-between gap-3 border-t border-[#f0efea] py-2"
        data-testid={testid}
      >
        <dt class="text-xs font-medium text-[#6f6d68]">{label}</dt>
        <dd class="m-0 text-right text-[12.5px] font-bold text-[#17161a]">{value}</dd>
      </div>
    </dl>
    """
  end

  defp of_period(nil, _period), do: gettext("this month, no budget set")
  defp of_period(cap, :day), do: gettext("of {$cap} today", cap: SpendPage.money(cap))
  defp of_period(cap, :month), do: gettext("of {$cap} this month", cap: SpendPage.money(cap))

  defp budget_lines(%{budget: nil} = month), do: [projected(month)]

  defp budget_lines(%{budget: budget} = month) do
    [
      {"trust-budget-run", gettext("For one run, at most"), per_run(budget.per_run)},
      {"trust-budget-reached", gettext("When it is reached"), Cells.at_limit(budget.at_limit)},
      projected(month),
      {"trust-budget-warn", gettext("Warn the owner at"), "#{budget.warn_at}%"}
    ]
  end

  defp per_run(nil), do: gettext("no limit set")
  defp per_run(most), do: SpendPage.money(most)

  defp projected(%{month: %{spent: spent, unpriced_calls: unpriced, projected: projected}}) do
    value =
      case Words.unknown?(spent, unpriced) do
        true -> gettext("n/a")
        false -> Words.cost(projected, unpriced)
      end

    {"trust-budget-projected", gettext("Projected for the month"), value}
  end

  @doc """
  The groups of `workflow`'s draft that have a level of their own ("Level for this group" in the
  builder), `{name, level}` in the draft's order, each at the level its steps run at: its own, or
  the workflow's when that is lower now. Read from the draft the page holds, with no query.
  """
  @spec group_levels(map()) :: [{String.t(), pos_integer()}]
  def group_levels(%{draft: %{}, level: level} = workflow) do
    for group <- Readable.of(workflow)["groups"] || [],
        own = group["level"],
        is_integer(own),
        do: {group["name"] || group["key"], min(own, level || own)}
  end

  def group_levels(_workflow), do: []

  defp evidence_class(:bad), do: "border-[#f0d5dc] bg-[#fdf4f6] text-[#a23a52]"
  defp evidence_class(:ok), do: "border-[#cfe9dc] bg-[#f3f8f4] text-[#177a53]"
  defp evidence_class(:warn), do: "border-[#f1dfb5] bg-[#fdf8ec] text-[#8a5a00]"
  defp evidence_class(_mute), do: "border-[#ecebe6] bg-[#f7f6f3] text-[#5c5a54]"

  defp matrix_class(:run), do: "bg-[#e9f6ef] text-[#177a53]"
  defp matrix_class(:after), do: "bg-[#17161a] text-white"
  defp matrix_class(_wait), do: "bg-[#fdf3dc] text-[#8a5a00]"

  @doc "The dot of a level history entry (`MishkaAutomationWeb.Trust.History.dot/1`)."
  @spec entry_dot(map()) :: String.t()
  defdelegate entry_dot(entry), to: History, as: :dot

  @doc ~s|What a level history entry did (`MishkaAutomationWeb.Trust.History.title/1`).|
  @spec entry_title(map()) :: String.t()
  defdelegate entry_title(entry), to: History, as: :title

  @doc "Why and by whom, for the reader `me` (`MishkaAutomationWeb.Trust.History.note/2`)."
  @spec entry_note(map(), String.t() | nil) :: String.t()
  def entry_note(entry, me \\ nil), do: History.note(entry, me)
end
