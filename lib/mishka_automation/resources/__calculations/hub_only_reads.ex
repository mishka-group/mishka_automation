# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.HubOnlyReads do
  @moduledoc "Whether a client of the hub only reads, for every row of a read at once (`MishkaAutomation.Hub.OnlyReads.clients/1`)."

  use Ash.Resource.Calculation

  alias MishkaAutomation.Hub.OnlyReads

  @impl true
  def load(_query, _opts, _context), do: [:read_only, :group, :site_id]

  @impl true
  def calculate(clients, _opts, _context), do: OnlyReads.clients(clients)
end
