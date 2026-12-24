# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.HubRuleRows do
  @moduledoc """
  The hub's rule tables (`MishkaAutomation.HubRowRule`, `MishkaAutomation.HubSiteRule`):
  mishka_gervaz's table, drawn as long as it has a row. Their total counts rules only
  (`MishkaAutomationWeb.Hub.RulePages`), so with no rule of its own it is 0 while the row that
  folds the other rules still stands.
  """

  use MishkaGervaz.Table.Behaviours.Template

  alias MishkaGervaz.Table.Templates.{Shared, Table}

  @impl true
  defdelegate label(), to: Table
  @impl true
  defdelegate icon(), to: Table
  @impl true
  defdelegate description(), to: Table
  @impl true
  defdelegate features(), to: Table
  @impl true
  defdelegate default_options(), to: Table

  @impl true
  defdelegate render_item(assigns), to: Table

  @impl true
  def name, do: :hub_rule_rows

  @impl true
  def render(assigns) do
    assigns
    |> assign(:empty?, assigns.empty? and Shared.table_counts(assigns.state).shown == 0)
    |> Table.render()
  end
end
