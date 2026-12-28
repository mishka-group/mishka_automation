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
  so the workflow Audit looks like the page editor's. Of its own it has one piece: a row breaks a long
  address instead of running over its card.
  """
  use Phoenix.Component

  use MishkaGervaz.Behaviours.UIAdapter, fallback: MishkaCmsBuilderWeb.UIAdapters.Audit

  alias MishkaCmsBuilderWeb.UIAdapters.Audit

  @doc "One finding, a long word of it broken at the card's edge."
  def audit_row(assigns) do
    ~H"""
    <div class="min-w-0 [overflow-wrap:anywhere]">{Audit.audit_row(assigns)}</div>
    """
  end
end
