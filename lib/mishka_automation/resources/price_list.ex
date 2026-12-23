# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PriceList do
  @moduledoc """
  The refresh of the models' price list (`MishkaAutomation.Spend.Prices`): AshOban runs `:refresh`
  once a day at 04:41, in the `automation` queue at the lowest priority, and a person who reads the
  spend runs it from Trust and budgets (**Try again**). A resource with no table: the list is one
  of the core's settings, the same for every site.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [AshOban],
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Spend.Prices
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  oban do
    scheduled_actions do
      schedule :refresh, "41 4 * * *" do
        action :refresh
        queue(:automation)
        priority 3
        worker_module_name(MishkaAutomation.Spend.Workers.RefreshPrices)
      end
    end
  end

  actions do
    action :refresh, :map do
      description "Reads the public price list of the models again; answers when it was last refreshed and when that failed since."
      run fn _input, _context -> {:ok, answer(Prices.refresh())} end
    end
  end

  policies do
    bypass AshOban.Checks.AshObanInteraction do
      authorize_if always()
    end

    policy always() do
      authorize_if {AccessPermissions, permissions: MishkaAutomation.Usage.readers()}
    end
  end

  defp answer(:off), do: %{at: nil, failed_at: nil}
  defp answer(state), do: state
end
