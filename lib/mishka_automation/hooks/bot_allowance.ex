# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BotAllowance do
  @moduledoc """
  Keeps a team from spending for a workflow's run what that run may not spend itself: a plugin on
  `"automation:ai:before_call"`, before the budget gate, which then stops a call that would pass what is left
  (`MishkaAutomation.Bots.Allowance`).

  A call of no team is left as it is with no query, one of a team that works for no limited run after one.
  """

  use MishkaInstaller.Event.Hook, event: "automation:ai:before_call", initial: %{priority: 5}

  alias MishkaAutomation.BotItem
  alias MishkaAutomation.Bots.Allowance
  alias MishkaAutomation.Spend.GroupCap

  @impl true
  def call(%{request: %{team_id: team_id, run_id: run_id} = request, site_id: site_id} = data)
      when is_binary(team_id) and is_binary(run_id) do
    with %BotItem{} = item <- BotItem.of_run(run_id, site_id),
         %Decimal{} = left <- Allowance.left(item) do
      %{"group" => group, "name" => name, "cap" => cap} =
        left |> Decimal.to_float() |> GroupCap.run()

      budget = %{group: group, name: name, cap: cap}
      {:reply, %{data | request: Map.update!(request, :group_budgets, &[budget | &1 || []])}}
    else
      _no_limit -> {:reply, data}
    end
  end

  def call(data), do: {:reply, data}
end
