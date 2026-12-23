# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.ExtractTest do
  @moduledoc """
  Extract's `heading`, by itself: the line of one field that another text repeats at its start is
  taken off (#269). The step's calls are in `test/mishka_automation/ai/step_types_test.exs`.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.AI.StepType.Extract

  doctest MishkaAutomation.AI.StepType.Extract, import: true

  @title "Mugs & cups are back"

  defp text(text), do: Extract.once(%{"title" => @title, "text" => text}, "title")["text"]

  test "a title repeated as the first line or heading is taken off, however it is written" do
    for repeated <- [
          "Mugs & cups are back\n\n",
          "  mugs & cups  are back\n",
          "# Mugs & cups are back\n",
          "<h1>Mugs &amp; cups are back</h1>",
          "<h2 class=\"x\"><strong>Mugs & cups are back</strong></h2>\n",
          "<p>Mugs & cups are back</p>\n\n",
          "<strong>Mugs & cups are back</strong>\n"
        ] do
      assert text(repeated <> "<p>From Monday.</p>\n<p>In blue.</p>") ==
               "<p>From Monday.</p>\n<p>In blue.</p>"
    end
  end

  test "a text that only begins like the title, or holds nothing else, stays whole" do
    for whole <- [
          "Mugs & cups are back on Monday.\n\nIn blue.",
          "<p>Mugs & cups are back on Monday.</p><p>In blue.</p>",
          "<p>Mugs & cups are back</p>",
          "<p>In blue.</p>\nMugs & cups are back",
          "Mugs & cups are back",
          "",
          "\n"
        ] do
      assert text(whole) == whole
    end
  end

  test "no heading, a field that is not there and values that are no text change nothing" do
    data = %{"title" => @title, "text" => @title <> "\nMore", "points" => [@title], "count" => 2}
    assert Extract.once(data, nil) == data
    assert Extract.once(data, "gone") == data
    assert Extract.once(data, "title") == %{data | "text" => "More"}
  end
end
