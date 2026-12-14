# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.RuleCells do
  @moduledoc """
  The cells of the hub's Rules table (`MishkaAutomation.HubRule`'s `:hub_rules`, #193): the tool
  a rule covers, what it does, its line and where it comes from. A rule of All sites on a site's
  page is locked: its source shows a lock once, and it has no Edit or Take away
  (`editable?/2`).

  ## Test ids

  `hub-rule-tool`, `hub-rule-cap` (with `data-cap`), `hub-rule-line`, `hub-rule-source` (with
  `data-source`: `site` or `master`) and `hub-rule-locked` on a locked row.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Page.Agent
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Hub.McpWindow
  alias MishkaCmsCore.Accounts.AdminSite

  @doc "The tool, prefix or every tool a rule covers."
  def tool(record) do
    assigns = %{tool: record.tool}

    ~H"""
    <span
      class={[Components.mono_font(), "text-xs font-semibold text-[#17161a] [overflow-wrap:anywhere]"]}
      data-testid="hub-rule-tool"
    >
      {(@tool == "*" && gettext("Every tool")) || @tool}
    </span>
    """
  end

  @doc "What a rule does, as a pill on one line."
  def cap(record) do
    assigns = %{cap: record.cap}

    ~H"""
    <span
      class="rounded-full bg-[#fbeef1] px-2 py-0.5 text-[11px] font-bold whitespace-nowrap text-[#a23a52]"
      data-testid="hub-rule-cap"
      data-cap={@cap}
    >
      {Agent.cap_text(@cap)}
    </span>
    """
  end

  @doc "What a person does, for a rule that keeps its tools for a person."
  def line(record) do
    assigns = %{line: record.line}

    ~H"""
    <span class="text-xs text-[#3a382f]" data-testid="hub-rule-line">{@line || "—"}</span>
    """
  end

  @doc "Where a rule comes from: this site, or All sites (locked on a site's page), the lock drawn once."
  def source(record, state) do
    source = if is_nil(record.site_id), do: :master, else: :site
    assigns = %{source: source, locked?: locked?(record, state.current_user)}

    ~H"""
    <span
      class="inline-flex items-center gap-1 text-xs whitespace-nowrap text-[#5c5a54]"
      data-testid="hub-rule-source"
      data-source={@source}
    >
      <span :if={@locked?} class="inline-flex" data-testid="hub-rule-locked">
        <Components.glyph name="lock" size={12} />
      </span>
      {Agent.source_text(@source)}
    </span>
    """
  end

  @doc """
  Whether `user` may edit or take away the rule `record` on this page: they hold the hub's manage
  area and the rule is of the page's own scope (All sites' only on All sites, for a master).
  """
  @spec editable?(map(), map()) :: boolean()
  def editable?(record, user), do: McpWindow.manage?(user) and not locked?(record, user)

  defp locked?(%{site_id: nil}, %{site_id: nil} = user), do: not AdminSite.master?(user)
  defp locked?(%{site_id: nil}, _user), do: true
  defp locked?(_site_rule, _user), do: false
end
