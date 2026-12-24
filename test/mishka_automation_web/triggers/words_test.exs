# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.WordsTest do
  @moduledoc """
  The order the kinds of trigger stand in wherever a page lists them: the design's, whatever the
  order they are installed in.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Triggers.Words

  test "the kinds and the Starts from filter stand in the design's order" do
    places = ~w(manual schedule event webhook chat signal)
    keys = Enum.map(Words.kinds(), & &1.key)

    assert Enum.filter(keys, &(&1 in places)) == Enum.filter(places, &(&1 in keys))
    assert Enum.map(Words.filter_options(), &elem(&1, 1)) == keys
  end
end
