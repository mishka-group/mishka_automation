# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.Helpers do
  @moduledoc """
  Small pure functions the run lists and the run log share.
  """

  @doc """
  The run number a search word names: `"42"`, `"#42"` and `"1,042"` give a number a run can have
  (0 up to the largest the database column keeps), any other word gives `nil`.

      iex> MishkaAutomation.Run.Helpers.run_number("#1,042")
      1042
      iex> MishkaAutomation.Run.Helpers.run_number("digest")
      nil
  """
  @spec run_number(String.t()) :: non_neg_integer() | nil
  def run_number(word) do
    digits = word |> String.trim_leading("#") |> String.replace(",", "")

    case Integer.parse(digits) do
      {number, ""} when number >= 0 and number < 2_147_483_648 -> number
      _other -> nil
    end
  end
end
