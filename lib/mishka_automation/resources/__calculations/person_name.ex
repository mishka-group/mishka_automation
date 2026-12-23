# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.PersonName do
  @moduledoc """
  The name of the person the attribute `by:` names, as the reader may read them
  (`MishkaAutomation.People.by_id/2`: a master as "A master" to a site's people), nil for nobody. A reader
  who may not read the accounts themselves still reads who it is. One query for every row of the read, none
  when no row names a person.

      calculate :owner_name, :string, {PersonName, by: :owner_id}
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.People

  @impl true
  def load(_query, opts, _context), do: [opts[:by]]

  @impl true
  def calculate(rows, opts, context) do
    names = rows |> Enum.map(&Map.get(&1, opts[:by])) |> People.by_id(context.actor)

    Enum.map(rows, fn row ->
      with %{name: name} <- names[Map.get(row, opts[:by])], do: name
    end)
  end
end
