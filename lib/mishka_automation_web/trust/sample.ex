# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Sample do
  @moduledoc """
  The dollar amounts of the sample values some pages still draw (the Overview's and a person's
  sample parts, each marked with the "Sample" chip, `MishkaAutomationWeb.Components.sample_chip/1`).
  Trust and budgets reads its spend and budgets since #267 (`MishkaAutomation.Spend.Budgets`).
  """

  @doc ~s(An amount in dollars: "$412.60", or "$600" with `decimals` 0.)
  @spec money(number(), 0 | 2) :: String.t()
  def money(value, decimals \\ 2)
  def money(value, 0), do: "$" <> Integer.to_string(round(value))
  def money(value, 2), do: "$" <> :erlang.float_to_binary(:erlang.float(value), decimals: 2)
end
