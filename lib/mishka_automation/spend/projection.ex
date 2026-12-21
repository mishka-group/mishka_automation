# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.Projection do
  @moduledoc """
  What a month will have spent by its last day at the pace it has kept so far, the "On track for
  $571 by 30 Nov" of the Trust board (#37): the spend so far, divided by the days that passed
  (today counts), times the days of the month. On the first day it is that day's spend times the
  month's days; on the last day it is the spend itself. Pure: no query.
  """

  @doc """
  The month's projection of `spent` on `today`, the site's day (`MishkaAutomation.Spend.today/2`),
  rounded to the cent:

      iex> MishkaAutomation.Spend.Projection.of(Decimal.new(10), ~D[2026-11-01])
      Decimal.new("300.00")
      iex> MishkaAutomation.Spend.Projection.of(Decimal.new(10), ~D[2026-11-30])
      Decimal.new("10.00")
  """
  @spec of(Decimal.t(), Date.t()) :: Decimal.t()
  def of(%Decimal{} = spent, %Date{day: passed} = today) do
    spent
    |> Decimal.div(passed)
    |> Decimal.mult(Date.days_in_month(today))
    |> Decimal.round(2)
  end
end
