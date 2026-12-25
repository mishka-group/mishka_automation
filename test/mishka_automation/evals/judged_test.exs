# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.JudgedTest do
  @moduledoc """
  The rules a judge reads, between the lines a person types and what an example keeps (#333): one a line,
  eight at most, each with the kind of problem it was written for.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Evals.Judged

  doctest Judged

  defp never(_rule), do: false

  test "a rule a line, none twice, and the kind of problem it was for is kept" do
    before = [Judged.rule("It is kind", "It is rude")]

    assert {:ok, [kind, short]} =
             Judged.expect(
               " It is kind \n\nIt is short\nIt is kind",
               before,
               &(&1 == "It is short")
             )

    assert kind == Judged.rule("It is kind", "It is rude")
    assert short == Judged.rule("It is short", nil, true)
    assert Judged.texts([kind, short]) == ["It is kind", "It is short"]
  end

  test "none, too many and a long one are refused in words" do
    assert {:error, none} = Judged.expect(" \n ", nil, &never/1)
    assert none =~ "one a line"
    assert {:error, many} = Judged.expect(Enum.map_join(1..9, "\n", &"Rule #{&1}"), nil, &never/1)
    assert many == Judged.too_many()
    assert {:error, long} = Judged.expect(String.duplicate("a", 301), nil, &never/1)
    assert unmarked(long) =~ "at most 300 letters"
  end

  defp unmarked(text), do: MishkaCmsCore.Localized.unmark(text)
end
