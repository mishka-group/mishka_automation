# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Helpers do
  @moduledoc """
  Small pure functions the Control map and its parts share.
  """

  @doc """
  A number with one decimal, for a drawing's coordinates (`12` reads `"12.0"`).

      iex> MishkaAutomationWeb.Control.Helpers.one_decimal(12)
      "12.0"
      iex> MishkaAutomationWeb.Control.Helpers.one_decimal(3.14159)
      "3.1"
  """
  @spec one_decimal(number()) :: String.t()
  def one_decimal(value), do: :erlang.float_to_binary(value / 1, decimals: 1)
end
