# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.TrialSpentTest do
  @moduledoc """
  What the usage rows of a trial say it spent (`MishkaAutomation.Evals.Trial.spent/1`): a call that was
  cut leaves its cost open and says nothing of its model's price.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Evals.Trial
  alias MishkaAutomation.Spend.Cut
  alias MishkaAutomation.Usage

  defp row(from, cost \\ nil, key \\ "write:1"),
    do: %Usage{cost_from: from, cost: cost && Decimal.new(cost), key: key}

  test "the calls that answered are summed, and one with no full price is said" do
    assert %{cost: nil, unpriced: false, open: false} = Trial.spent([])

    assert %{cost: cost, unpriced: false, open: false} =
             Trial.spent([row(:provider, "0.02"), row(:price_list, "0.03")])

    assert Decimal.equal?(cost, "0.05")
    assert %{unpriced: true} = Trial.spent([row(:partial, "0.01"), row(:provider, "0.02")])
    assert %{unpriced: true} = Trial.spent([row(:none)])
  end

  test "a call that was cut leaves the cost open, beside what the others cost" do
    cut = row(:none, nil, "write:1" <> Cut.new_suffix())
    assert %{cost: nil, unpriced: false, open: true} = Trial.spent([cut])

    assert %{cost: cost, unpriced: false, open: true} = Trial.spent([cut, row(:provider, "0.02")])
    assert Decimal.equal?(cost, "0.02")
  end
end
