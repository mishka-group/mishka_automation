# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.UIAdapter.Audit do
  @moduledoc """
  The mishka_gervaz UI adapter the workflow builder's Audit is mounted with
  (`audit ui_adapter` in `MishkaAutomationWeb.Builder.WorkflowKind`).

  It falls back to the builder's `MishkaCmsBuilderWeb.UIAdapters.Audit`, which passes its Audit
  pieces on (`audit_summary/1`, `audit_chip/1`, `audit_group_head/1`, `audit_row/1`,
  `audit_passed_row/1`, `audit_fix_button/1`, `audit_note/1`) along with every gervaz component,
  so the workflow Audit looks like the page editor's until a piece here says otherwise:

    * the summary never says that nothing stops a publish while a warning is open, since the first
      try in the sandbox is one and a publish waits for it
      (`MishkaAutomation.Builder.Publishing.holds?/1`);
    * a row breaks a long address instead of running over its card.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  use MishkaGervaz.Behaviours.UIAdapter, fallback: MishkaCmsBuilderWeb.UIAdapters.Audit

  alias MishkaCmsBuilderWeb.UIAdapters.Audit

  @doc "The summary card, its line true to what a publish waits for."
  def audit_summary(%{counts: %{error: 0, warning: warnings}} = assigns) when warnings > 0 do
    assigns
    |> assign(
      :summary,
      gettext("No errors. If a warning has to be solved before you publish, it says so.")
    )
    |> Audit.audit_summary()
  end

  def audit_summary(assigns), do: Audit.audit_summary(assigns)

  @doc "One finding, a long word of it broken at the card's edge."
  def audit_row(assigns) do
    ~H"""
    <div class="min-w-0 [overflow-wrap:anywhere]">{Audit.audit_row(assigns)}</div>
    """
  end
end
