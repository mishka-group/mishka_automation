# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.BudgetRaised do
  @moduledoc """
  The change of a `MishkaAutomation.Budget` raises it: a new cap, `per_run` or `per_loop` above the
  one it has, or one of the last two taken off.
  Its own owner may lower a budget or change its warning line, never raise it; a raise is the
  owner's of the level above (#37):

      forbid_if MishkaAutomation.Resources.Checks.BudgetRaised
      authorize_if expr(...its own owner...)

  No query: it compares the changeset with the row it changes.
  """

  use Ash.Policy.SimpleCheck

  @impl true
  def describe(_opts), do: "the change raises the budget"

  @impl true
  def match?(_actor, %{subject: %Ash.Changeset{data: %{cap: _cap} = was} = changeset}, _opts) do
    Enum.any?([:cap, :per_run, :per_loop], fn field ->
      raised?(Map.fetch!(was, field), Ash.Changeset.get_attribute(changeset, field))
    end)
  end

  def match?(_actor, _context, _opts), do: false

  defp raised?(nil, _now), do: false
  defp raised?(_was, nil), do: true
  defp raised?(was, now), do: Decimal.gt?(now, was)
end
