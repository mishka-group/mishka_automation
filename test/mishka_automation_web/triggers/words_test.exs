# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.WordsTest do
  @moduledoc """
  The order of the Workflows list's "Starts from" filter: the design's, whatever the order the kinds
  of trigger are installed in.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Triggers.Words

  test "the Starts from filter holds every kind, in the design's order" do
    places = ~w(manual schedule event webhook chat signal)
    keys = Enum.map(Words.filter_options(), &elem(&1, 1))

    assert Enum.filter(keys, &(&1 in places)) == Enum.filter(places, &(&1 in keys))
    assert Enum.sort(keys) == Words.kinds() |> Enum.map(& &1.key) |> Enum.sort()
  end
end
