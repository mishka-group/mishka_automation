# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Clean.Numbers do
  @moduledoc """
  Writes `[number]` where a long number stood in a text an eval example is made of (#331): ten digits or
  more, in one run or in groups of four, and an account number that begins with two letters and two
  digits. A number inside a web address stays, since the address is what the example is about.
  """

  use MishkaAutomation.Evals.Cleaner,
    key: "eval.numbers",
    label: "Long numbers",
    summary: "Writes [number] where a long number stood."

  @impl true
  def clean(text, _context), do: {:ok, String.replace(text, long(), &written/1)}

  # A web address first, so what stands in it is matched by it and stays.
  defp long,
    do:
      ~r/https?:\/\/\S+|\b[A-Z]{2}\d{2}(?:[ ]?[A-Z0-9]{4}){2,7}(?:[ ]?[A-Z0-9]{1,3})?\b|(?<![\w.+])\d{4}(?:[ -]\d{4}){2,4}(?!\w)|(?<![\w.+])\d{10,}(?!\w)/u

  defp written("http" <> _rest = address), do: address
  defp written(_number), do: "[number]"
end
