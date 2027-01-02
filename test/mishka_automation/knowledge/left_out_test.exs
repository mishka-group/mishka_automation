# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.LeftOutTest do
  @moduledoc """
  What the cleaners left out of a text, as its version keeps it, and its way back (#432).
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Knowledge.{Capture, Cleaner, LeftOut, Parser}

  doctest LeftOut

  @page "# Mugs\n\nSkip to content\n\nA blue mug.\n\nShare\n\n- Accept all\n- Reject all\n\nIt holds tea."

  defp cleaned do
    {:ok, %{blocks: blocks}} = Parser.parse(Parser.Markdown, @page)
    cleaned = Cleaner.run(blocks)
    {Capture.markdown(cleaned.blocks), LeftOut.of(cleaned)}
  end

  test "each block brought back, in any order, makes the page whole again" do
    {text, left_out} = cleaned()
    assert text == "# Mugs\n\nA blue mug.\n\nIt holds tea."
    assert [_skip, _share, _cookies] = left_out

    for order <- [[0, 1, 2], [2, 1, 0], [1, 2, 0]] do
      {whole, _left_out} =
        Enum.reduce(order, {text, left_out}, fn index, {text, left_out} ->
          {:ok, text, left_out} = LeftOut.back(text, left_out, index)
          {text, left_out}
        end)

      assert whole == @page
    end
  end

  test "one that is back already, or is not there, changes nothing" do
    {text, left_out} = cleaned()
    {:ok, text, left_out} = LeftOut.back(text, left_out, 0)
    for index <- [0, 3, -1], do: assert(LeftOut.back(text, left_out, index) == :error)
  end

  test "a page read again keeps what a person brought back" do
    {text, left_out} = cleaned()
    {:ok, back, before} = LeftOut.back(text, left_out, 1)
    assert {^back, ^before} = LeftOut.again(text, left_out, before)
    assert LeftOut.again(text, left_out, nil) == {text, left_out}
  end

  test "a text with very much left out keeps the first of it" do
    share = %{block: %{type: :paragraph, text: "Share"}, why: "Said twice", by: "broken", at: 0}
    assert length(LeftOut.of(%{left_out: List.duplicate(share, 400)})) == 300
    long = put_in(share.block.text, String.duplicate("a", 40_000))
    assert length(LeftOut.of(%{left_out: List.duplicate(long, 4)})) == 2
  end
end
