# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.PageTextTest do
  @moduledoc """
  A text with HTML as a decision card says it (`MishkaAutomation.Tools.PageText`): in words, with every
  address, or as it is written when words would not tell all of it.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Tools.PageText

  doctest PageText

  test "blocks stay apart, words inside a line stay together" do
    text = "<h2>Tea</h2>\n<ul class=\"x\"><li>Hot</li><li>b<b>old</b></li></ul>Two<br>lines"
    assert PageText.words(text) == {:read, "Tea Hot bold Two lines"}
  end

  test "signs and quotes of a text stay as a reader sees them" do
    assert PageText.words(~s(<p>It's "hot" &amp; 2 &gt; 1</p>)) == {:read, ~s(It's "hot" & 2 > 1)}

    for line <- ["<br>", "<br/>", "<br />"],
        do: assert(PageText.words("<p>Two#{line}lines</p>") == {:read, "Two lines"})
  end

  test "says each address: of a link, one that leads into the site or runs a script, and a picture" do
    text =
      ~s|<a href="/admin">one</a> <a href="javascript:x()">two</a> | <>
        ~s|<a href="https://a.example">https://a.example</a> <img src="https://a.example/p.png" alt="A cup">|

    assert {:read, words} = PageText.words(text)

    assert unmarked(words) ==
             "one (/admin) two (javascript:x()) https://a.example " <>
               "(Picture: A cup, https://a.example/p.png)"
  end

  test "a text its words would not tell whole stays as it is written" do
    for text <- [
          "<p>Tea</p><script>x()</script>",
          "<p>Tea<!-- not said --></p>",
          ~s(<p style="display:none">Tea</p>),
          ~s(<p title="more">Tea</p>),
          ~s(<iframe src="https://a.example"></iframe>),
          ~s(<p>Tea</p><a href="https://a.example),
          ~s(<a href="https://a.example" href="https://b.example">Tea</a>),
          "<b>Tea</b> See <https://a.example> and List<Item>",
          "<b>Tea</b> before </body>",
          "<b>Tea</b> before </p say=no>",
          "<table><tr><td>Tea</td></tr></body></table>",
          "<b>Tea</b><!doctype no>",
          "<b>Tea</b> <a href=\"/a\"",
          "<ul><li>Tea<li>Mugs</ul>",
          "Tea & 1 < 2"
        ],
        do: assert(PageText.words(text) == :as_written, text)
  end
end
