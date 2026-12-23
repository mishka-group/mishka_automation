# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.WordsTest do
  @moduledoc "Text of a run is only read on GitHub: it tells nobody, closes nothing and shows no HTML."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Hosts.GitHub.Words

  doctest Words

  @gap "\u200B"

  test "leaves no sign GitHub acts on, however it is written" do
    for text <- [
          "@octocat",
          "cc:@octocat/team",
          "**@octocat**",
          "&#64;octocat",
          "&commat;octocat",
          "<b>hi</b>",
          "<!-- hidden -->",
          "</details>",
          "![p](https://evil.example/p.png)",
          "fixes #12",
          "FIXES: #12",
          "_Closes_ https://github.com/a/b/issues/1",
          "resolved a/b#12",
          "gh-12",
          "GH-12"
        ] do
      quiet = Words.quiet(text)
      assert String.replace(quiet, @gap, "") == text

      refute quiet =~
               ~r/@\w|&[#a-z]|<[!\/a-z]|!\[|#\d|gh-\d|(?<![a-z])(?:close[sd]?|fix(?:es|ed)?|resolve[sd]?)(?![a-z])/i
    end
  end

  test "leaves a heading, a list, a quote, code and a plain sentence as they are" do
    text =
      "# What\n\n## Why\n\n- a prefix, a suffix\n> said\n\n```elixir\nx = 1 < 2\n```\nA & B, 5 # 6"

    assert Words.quiet(text) == text
  end

  test "drops the letters that turn a line and the ones nobody sees" do
    assert Words.quiet("a\u202Eb\u2066c\u0000d\te\r\nf") == "abcd\te\nf"
  end

  test "cuts a long text, and a title is one short line" do
    assert Words.quiet(String.duplicate("a", 20_001)) == String.duplicate("a", 20_000) <> "…"
    assert Words.title("One\n two\t three ") == "One two three"
    assert String.length(Words.title(String.duplicate("a", 300))) == 201
    assert Words.quiet(nil) == ""
  end
end
