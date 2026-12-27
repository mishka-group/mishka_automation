# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.PersonText do
  @moduledoc """
  The name of the person a record points at through the relationship `relationship` (an option),
  as the reader may see it: their name, "A master" or "someone" (`MishkaAutomation.People.names/3`).
  It finds the accounts the relationship alone does not (a master's in a site's tenant, and any when
  the reader may not read the core's accounts) with one query for every row of the read.

      calculate :owner_text, :string, {MishkaAutomation.Resources.Calculations.PersonText, relationship: :owner}
  """

  use Ash.Resource.Calculation

  @impl true
  def init(opts) do
    case opts[:relationship] do
      relationship when is_atom(relationship) and not is_nil(relationship) -> {:ok, opts}
      _other -> {:error, "PersonText needs `relationship:`, the relationship to the account."}
    end
  end

  @impl true
  def load(_query, opts, _context) do
    relationship = opts[:relationship]
    [String.to_existing_atom("#{relationship}_id"), {relationship, [:email, :name]}]
  end

  @impl true
  def calculate(records, opts, context),
    do: MishkaAutomation.People.names(records, opts[:relationship], context.actor)
end
