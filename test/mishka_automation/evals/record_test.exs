# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.RecordTest do
  @moduledoc """
  When a judge may stop something (#333): only when the low end of what its record says is at the site's
  line, on the good answers and on the bad ones alike, and what it still needs, in counts.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Evals.Record

  doctest Record

  defp counts({accepted, good}, {caught, bad}),
    do: %{good: good, accepted: accepted, bad: bad, caught: caught}

  test "a good record on one side alone proves nothing, and a higher line asks for more" do
    refute Record.proven?(counts({50, 50}, {9, 10}), 80)
    refute Record.proven?(counts({9, 10}, {50, 50}), 80)
    assert Record.proven?(counts({47, 50}, {24, 25}), 80)
    refute Record.proven?(counts({47, 50}, {24, 25}), 90)
    assert Record.proven?(counts({35, 35}, {35, 35}), 90)
  end

  test "the sentence says what is missing, in counts" do
    said = &(&1 |> counts(&2) |> Record.missing(80) |> MishkaCmsCore.Localized.unmark())

    assert said.({7, 7}, {2, 2}) ==
             "It needs at least 16 good and 16 bad marked answers; you have 7 and 2."

    assert said.({7, 7}, {2, 3}) ==
             "It needs at least 16 good marked answers; you have 7. With 1 miss it needs 25 bad ones; you have 3."

    assert said.({20, 20}, {10, 12}) == "With 2 misses it needs 33 bad ones; you have 12."
    assert Record.missing(counts({16, 16}, {16, 16}), 80) == nil
  end

  test "fifty of each is a record to rely on" do
    refute Record.plenty?(counts({16, 16}, {16, 16}))
    assert Record.plenty?(counts({50, 50}, {50, 50}))
  end
end
