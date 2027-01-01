# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.LessonPickTest do
  @moduledoc "A step as one word of an address, and what counts as a list kept to something (#420)."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Learning.LessonPick

  doctest LessonPick

  test "a list is kept to something only when a part says what" do
    refute LessonPick.narrowed?(%{})
    refute LessonPick.narrowed?(%{q: nil, workflow: nil, step: nil, worse: false})
    for kept <- [%{q: "price"}, %{worse: true}], do: assert(LessonPick.narrowed?(kept))
  end
end
