# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.HubOffList do
  @moduledoc "Whether the person of a client of the hub is not on its MCP's list, for every row of a read at once (`MishkaAutomation.Hub.Lists.off/1`)."

  use Ash.Resource.Calculation

  alias MishkaAutomation.Hub.Lists

  @impl true
  def load(_query, _opts, _context), do: [:group, :user_id, :site_id, :revoked_at]

  @impl true
  def calculate(clients, _opts, _context), do: Lists.off(clients)
end
