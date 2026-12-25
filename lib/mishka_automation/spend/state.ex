# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.State do
  @moduledoc """
  Where a budget stands with what it spent in its period, the three states the Trust board draws
  (#37): `:on_track` under its warning line, `:near_limit` from the warning line (80% unless
  set) up to the cap, and `:held` at the cap or over it. The same lines hold for a month's
  budget and a day's; the spend handed in is its own period's (`MishkaAutomation.Spend.spent/3`).
  Pure: no query.
  """

  @typedoc "Where a budget stands."
  @type t :: :on_track | :near_limit | :held

  @doc """
  The state of `budget` (its `cap` and `warn_at`) once `spent` is spent:

      iex> budget = %{cap: Decimal.new(100), warn_at: 80}
      iex> MishkaAutomation.Spend.State.of(budget, Decimal.new("79.99"))
      :on_track
      iex> MishkaAutomation.Spend.State.of(budget, Decimal.new(80))
      :near_limit
      iex> MishkaAutomation.Spend.State.of(budget, Decimal.new(100))
      :held
  """
  @spec of(%{cap: Decimal.t(), warn_at: pos_integer()}, Decimal.t()) :: t()
  def of(%{cap: cap, warn_at: warn_at}, %Decimal{} = spent) do
    cond do
      Decimal.compare(spent, cap) != :lt -> :held
      Decimal.compare(Decimal.mult(spent, 100), Decimal.mult(cap, warn_at)) != :lt -> :near_limit
      true -> :on_track
    end
  end

  @doc """
  The whole percent of `cap` that `spent` is; all of a cap of 0.

      iex> MishkaAutomation.Spend.State.share(Decimal.new(30), Decimal.new(40))
      75
      iex> MishkaAutomation.Spend.State.share(Decimal.new(0), Decimal.new(0))
      100
  """
  @spec share(Decimal.t(), Decimal.t()) :: non_neg_integer()
  def share(%Decimal{} = spent, %Decimal{} = cap) do
    case Decimal.gt?(cap, 0) do
      true -> spent |> Decimal.mult(100) |> Decimal.div_int(cap) |> Decimal.to_integer()
      false -> 100
    end
  end
end
