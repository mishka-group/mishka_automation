# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.FittingTest do
  @moduledoc "What an agent's words fit (`Fitting`)."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Builder.Fitting

  doctest Fitting

  test "a word few items have weighs more, an item's own key counts twice, and no words keep all" do
    items = [{"new", "a new card"}, {"card", "anything"}, {"blog", "a new card of a blog"}]
    best = &Fitting.best(items, Fitting.words(&1), fn item -> item end)

    assert [{"blog", _}, _, _] = best.("new blog card")
    assert [{"card", _} | _] = best.("cards")
    assert best.("") == items
    assert best.("submarine") == []
  end
end
