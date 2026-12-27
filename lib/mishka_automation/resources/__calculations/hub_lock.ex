# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.HubLock do
  @moduledoc """
  What keeps the person `person_id` of the site `person_site_id` (nil for a master) from answering
  a card and from reading its words, by `MishkaAutomation.Decisions.Audience.hub_lock/1`: of an MCP
  hub card `:none`, `:rights`, `:master_only` or `:own`, of one that asks to share a note `:none`,
  `:not_yours`, `:owner_first`, `:gone` or `:kept`; `:none` for any other card. The database
  answers it.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Decisions.Audience

  @impl true
  def expression(_opts, %{arguments: arguments}),
    do: arguments.person_id |> Audience.person(arguments[:person_site_id]) |> Audience.hub_lock()
end
