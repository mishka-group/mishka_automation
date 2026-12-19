# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.HubLock do
  @moduledoc """
  What keeps the person `person_id` of the site `person_site_id` (nil for a master) from answering
  an MCP hub card, by `MishkaAutomation.Decisions.Audience.hub_lock/1`: `:none`, `:rights` (only
  someone with at least the rights of the person it acts as) or `:master_only`. `:none` for any
  other card. The database answers it.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Decisions.Audience

  @impl true
  def expression(_opts, %{arguments: arguments}),
    do: arguments.person_id |> Audience.person(arguments[:person_site_id]) |> Audience.hub_lock()
end
