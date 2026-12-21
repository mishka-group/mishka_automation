# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.BudgetRaised do
  @moduledoc """
  The change of a `MishkaAutomation.Budget` raises its cap: the new cap is above the one it has.
  Its own owner may lower a budget or change its warning line, never raise it; a raise is the
  owner's of the level above (#37):

      forbid_if MishkaAutomation.Resources.Checks.BudgetRaised
      authorize_if expr(...its own owner...)

  No query: it compares the changeset with the row it changes.
  """

  use Ash.Policy.SimpleCheck

  @impl true
  def describe(_opts), do: "the change raises the budget's cap"

  @impl true
  def match?(
        _actor,
        %{subject: %Ash.Changeset{data: %{cap: %Decimal{} = was}} = changeset},
        _opts
      ) do
    case Ash.Changeset.get_attribute(changeset, :cap) do
      %Decimal{} = cap -> Decimal.gt?(cap, was)
      _same -> false
    end
  end

  def match?(_actor, _context, _opts), do: false
end
