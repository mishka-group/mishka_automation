# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.MarksTest do
  @moduledoc "The five marks of a message's text, and how a long text is cut."

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias MishkaAutomation.Channels.Marks

  doctest Marks

  defp text(marks) do
    Enum.map_join(marks, fn
      {:link, words, _url} -> words
      {_kind, text} -> text
    end)
  end

  test "each mark is read, and what is not closed or stands in a word is plain" do
    assert [{:bold, "a b"}, {:plain, " "}, {:italic, "c"}, {:plain, " "}, {:code, "d_e"}] =
             Marks.read("**a b** _c_ `d_e`")

    for plain <- [
          "order_id and user_id",
          "2 ** 3",
          "**open",
          "** a **",
          "[words](http://a.test)",
          "[words](https://)",
          "- a line",
          "**two\nlines**"
        ],
        do: assert(Marks.read(plain) == [{:plain, plain}])
  end

  test "a text is cut at a line, then at a word, then anywhere" do
    assert ["aaaa bbbb", "cccc"] = "aaaa bbbb\ncccc" |> Marks.parts(10) |> Enum.map(&text/1)

    assert ["aaaa bbbb", "cccc dddd"] =
             "aaaa bbbb cccc dddd" |> Marks.parts(10) |> Enum.map(&text/1)

    assert ["aaaaaaaaaa", "aa"] = "aaaaaaaaaaaa" |> Marks.parts(10) |> Enum.map(&text/1)
  end

  test "a mark that is cut goes on as the same mark, and a short one moves whole" do
    assert [[{:bold, "aaaa bbbb"}], [{:bold, "cccc"}]] = Marks.parts("**aaaa bbbb cccc**", 10)

    assert [[{:plain, "aaaaa "}], [{:link, "bbbbbb", "https://a.test"}]] =
             Marks.parts("aaaaa [bbbbbb](https://a.test)", 10)
  end

  property "no part is over the limit, and no letter is lost" do
    check all(
            text <- string([?a..?c, ?_, ?*, ?`, ?\s, ?\n, ?[, ?], ?é], max_length: 200),
            limit <- integer(1..40)
          ) do
      parts = Marks.parts(text, limit)
      assert Enum.all?(parts, &(String.length(text(&1)) <= limit))

      letters = &String.replace(&1, [" ", "\n"], "")

      assert parts |> Enum.map_join(&text/1) |> letters.() ==
               text |> Marks.read() |> text() |> letters.()
    end
  end
end
