# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.RuleWindow do
  @moduledoc """
  The rule a workflow goes by, on its Trust tab: the card that says it (`card/1`), and the window that gives
  it its own (`window/1`).

  The card says when it may ask for the next level and when it drops one, by its site's rule or by its own
  with the site's numbers beside it (`MishkaAutomation.Workflow.Trust.rule_of/1`), the days the runs need and
  what a good run is in the words of New workflow (`MishkaAutomationWeb.Templates.WorkflowParts`). Whoever may change its
  settings has "Set its own rule", or "Change" and "Use the site's rule" once it has one; they rest while it is
  archived. The window's form is `MishkaAutomation.Workflow.Page.OwnRuleForm`; who may make a number easier than
  the site's is the workflow's `:set_trust_rule`'s to say.

  ## Test ids

  `workflow-trust-rule` (with `data-own`), `trust-rule-up`, `trust-rule-days`, `trust-rule-help`, `trust-rule-down`, `trust-rule-own`,
  `trust-rule-set`, `trust-rule-site`; in the window `trust-rule-window`, `trust-rule-failing`, `trust-rule-cancel`,
  `trust-rule-save`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Scope
  alias MishkaAutomation.Workflow.Page.OwnRuleForm
  alias MishkaAutomation.Workflow.{States, Trust}
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind

  @id "trust-rule-window"

  @doc "The id of the window."
  @spec id() :: String.t()
  def id, do: @id

  attr(:workflow, :map, required: true)
  attr(:may?, :boolean, required: true, doc: "Whether the reader may change its settings.")

  @doc "The card of the rule, under the level's."
  def card(assigns) do
    assigns =
      assign(assigns,
        own?: assigns.workflow.trust_rule != nil,
        rule: Trust.rule_of(assigns.workflow),
        site: Trust.rule(assigns.workflow.site_id),
        rests: WorkflowParts.rests(assigns.workflow)
      )

    ~H"""
    <section
      class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid="workflow-trust-rule"
      data-own={to_string(@own?)}
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <div class="flex min-w-0 flex-wrap items-center gap-2">
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Its rule")}
          </h2>
          <span
            :if={@own?}
            class="rounded-[20px] bg-[#f2f1fc] px-2.5 py-0.5 text-[11px] font-bold text-[#3b37a8]"
            data-testid="trust-rule-own"
          >
            {gettext("Own rule")}
          </span>
        </div>
        <div :if={@may?} class="flex flex-wrap gap-2">
          <Components.action_button why={@rests} phx-click="own_rule" data-testid="trust-rule-set">
            {if @own?, do: gettext("Change"), else: gettext("Set its own rule")}
          </Components.action_button>
          <Components.action_button
            :if={@own?}
            why={@rests}
            phx-click="own_rule_site"
            data-testid="trust-rule-site"
          >
            {gettext("Use the site's rule")}
          </Components.action_button>
        </div>
      </div>
      <p class="m-0 mt-[3px] text-xs font-medium text-[#6f6d68]">
        {if @own?,
          do: gettext("The site's rule does not apply to it while it has its own."),
          else: gettext("It uses the site's rule.")}
      </p>
      <dl class="m-0 mt-3 grid grid-cols-1 gap-x-4 gap-y-1 text-[12.5px] leading-[1.55] sm:grid-cols-[170px_minmax(0,1fr)]">
        <dt class="font-semibold text-[#6f6d68]">{gettext("To ask for the next level")}</dt>
        <dd class="m-0 mb-1.5 font-semibold text-[#3a382f]" data-testid="trust-rule-up">
          {up(@rule, @own? && @site)}
          <span class="block font-medium text-[#5c5a54]" data-testid="trust-rule-days">
            {WorkflowParts.days_words(@rule)}
          </span>
        </dd>
        <dt class="font-semibold text-[#6f6d68]">{gettext("To drop one level")}</dt>
        <dd class="m-0 font-semibold text-[#3a382f]" data-testid="trust-rule-down">
          {down(@rule, @own? && @site)}
        </dd>
      </dl>
      <Components.help
        id="trust-rule-help"
        help={WorkflowParts.level_help()}
        testid="trust-rule-help"
      />
    </section>
    """
  end

  @doc "When a workflow with `rule` may ask for the next level, with the numbers of `site` beside them when given."
  @spec up(map(), map() | false) :: String.t()
  def up(rule, site \\ false)

  def up(rule, false),
    do:
      gettext(
        ".input {$runs :number}\n.input {$row :number}\n.match $runs $row\n* one {{{$runs} runs at its level, the last one good}}\n* * {{{$runs} runs at its level, the last {$row} in a row good}}",
        runs: rule.runs,
        row: rule.in_a_row
      )

  def up(rule, site),
    do:
      gettext(
        ".input {$runs :number}\n.input {$row :number}\n.match $runs $row\n* one {{{$runs} runs at its level (site: {$site_runs}), the last one good (site: {$site_row})}}\n* * {{{$runs} runs at its level (site: {$site_runs}), the last {$row} in a row good (site: {$site_row})}}",
        runs: rule.runs,
        row: rule.in_a_row,
        site_runs: site.runs,
        site_row: site.in_a_row
      )

  @doc "When a workflow with `rule` drops one level, with the numbers of `site` beside them when given."
  @spec down(map(), map() | false) :: String.t()
  def down(rule, site \\ false)

  def down(rule, false),
    do:
      gettext("{$failed}, or {$held}",
        failed: failed(rule.drop_after),
        held: held(rule.drop_checks)
      )

  def down(rule, site),
    do:
      gettext("{$failed} (site: {$site_failed}), or {$held} (site: {$site_held})",
        failed: failed(rule.drop_after),
        held: held(rule.drop_checks),
        site_failed: site.drop_after,
        site_held: site.drop_checks
      )

  defp failed(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 failed run}}\n* {{{$count} failed runs in a row}}",
        count: count
      )

  defp held(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 run held by a check}}\n* {{{$count} runs in a row held by a check}}",
        count: count
      )

  @doc "What the window of `workflow` begins with for `actor`, read as it opens; the map the page keeps."
  @spec opened(map(), map()) :: map()
  def opened(workflow, actor) do
    defaults = OwnRuleForm.defaults(workflow, actor)
    %{defaults: defaults, failing?: defaults.easier? and workflow.shown_state == :failing}
  end

  attr(:workflow, :map, required: true)
  attr(:ruling, :map, required: true, doc: "What `opened/2` read.")
  attr(:form_id, :string, required: true)
  attr(:user, :map, required: true)

  @doc "The window. Its form keeps it open until Cancel, its X or Escape, which ask first when it is typed in."
  def window(assigns) do
    assigns = assign(assigns, id: @id)

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="shield"
      title={gettext("The own rule of \"{$name}\"", name: @workflow.name)}
      sub={
        gettext(
          "It holds at once, with no publish. Its level, the runs counted so far and an open request stay as they are."
        )
      }
      request_close={Windows.ask_close(@id)}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <p
        :if={@ruling.failing?}
        class="m-0 mb-3 rounded-xl border border-[#f1dfb5] bg-[#fdf8ec] px-3 py-2.5 text-[12.5px] font-semibold leading-[1.55] text-[#8a5a00]"
        data-testid="trust-rule-failing"
      >
        {gettext(
          "Its latest run failed. Until that is fixed, no number can be easier than the site's."
        )}
      </p>
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={OwnRuleForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@ruling.defaults}
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button
          phx-click={Windows.ask_close(@id)}
          class="h-10"
          data-testid="trust-rule-cancel"
        >
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          class={Tailwind.working_class()}
          data-testid="trust-rule-save"
        >
          <Tailwind.working label={gettext("Saving…")}>
            {gettext("Save its rule")}
          </Tailwind.working>
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  @doc "Gives `workflow` its site's rule again, as the reader, and says in a toast what it needs now, or why not."
  @spec use_site(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def use_site(socket, workflow) do
    case Scope.update(workflow, :set_trust_rule, %{rule: nil}, socket.assigns.current_user) do
      {:ok, set} ->
        Toast.push(
          socket,
          :ok,
          gettext("It uses the site's rule again: {$rule}.", rule: set |> Trust.rule_of() |> up())
        )

      {:error, error} ->
        Toast.push(socket, :warn, States.message(error))
    end
  end
end
