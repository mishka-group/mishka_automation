# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.PersonShown do
  @moduledoc """
  The person the attribute `by:` names, as a table that draws a name over an address shows them to the
  reader: `%{name:, address:}` (`MishkaAutomation.People.shown/2` and `shown_address/2`: a master as "A
  master" with no address to a site's people), nil for nobody and for an account that is gone. A reader who
  may not read the accounts themselves still reads who it is. One query for every row of the read, none when
  no row names a person.

      calculate :person, :map, {PersonShown, by: :user_id}
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.People

  @impl true
  def load(_query, opts, _context), do: [opts[:by]]

  @impl true
  def calculate(rows, opts, context) do
    accounts = rows |> Enum.map(&Map.get(&1, opts[:by])) |> People.accounts()

    Enum.map(rows, fn row ->
      with %{} = account <- accounts[Map.get(row, opts[:by])] do
        %{
          name: People.shown(account, context.actor),
          address: People.shown_address(account, context.actor)
        }
      end
    end)
  end
end
