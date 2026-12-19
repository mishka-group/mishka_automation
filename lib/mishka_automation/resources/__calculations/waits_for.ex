# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.WaitsFor do
  @moduledoc """
  Whether a decision card waits for the person `person_id` of the site `person_site_id` (nil for
  a master), by the one rule of `MishkaAutomation.Decisions.Audience.waits_for/3`; with
  `only_named`, only when it names them. The database answers it: a filter on it reads only the
  cards that wait for the person. A read with a tenant asks that site's role table, one with none
  every site's. `reads_all`, when the reader's own permissions already say whether they read every
  card of their site, leaves that part of the rule out (`MishkaAutomation.Decisions.Audience.person/3`).

      Ash.Query.filter(MishkaAutomation.Wait, waits_for(person_id: ^id, person_site_id: ^site_id))
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Decisions.Audience

  @impl true
  def expression(_opts, %{arguments: arguments} = context) do
    arguments.person_id
    |> Audience.person(arguments[:person_site_id], arguments[:reads_all])
    |> Audience.waits_for(arguments[:only_named] == true, sites(context))
  end

  defp sites(%{tenant: tenant}) when is_binary(tenant), do: {:site, tenant}
  defp sites(_context), do: :all
end
