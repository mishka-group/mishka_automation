# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.RulePages do
  @moduledoc """
  How the hub's rule tables (`MishkaAutomation.HubRowRule`, `MishkaAutomation.HubSiteRule`) count
  what they show: mishka_gervaz's pagination, whose total is the rules on the page. The row that
  folds the other rules (`MishkaAutomation.Hub.RuleRows`) is no rule, so it is not counted.
  """

  use MishkaGervaz.Table.Web.DataLoader.PaginationHandler

  def load_page(state, query, page, action, tenant) do
    case super(state, query, page, action, tenant) do
      {page, %{results: rows} = read, reset, info} ->
        before = if reset, do: 0, else: state.total_count || 0
        rules = Enum.count(rows, &(&1.kind == :rule))
        {page, read, reset, Map.put(info, :total_count, before + rules)}

      {:error, _error} = failed ->
        failed
    end
  end
end
