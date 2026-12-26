# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.RuleRowsTest do
  @moduledoc "The rows a person fills are the checks an example keeps, and come back as the same rows (#330)."
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Evals.Page.RuleRows

  @title "steps.write.output.title"

  defp row(rule, path, value \\ nil, soft \\ false),
    do: %{"rule" => rule, "path" => path, "value" => value, "soft" => soft}

  defp check(key, options, must \\ true),
    do: %{"check" => key, "options" => options, "must" => must}

  test "a check is named by the words of the row that says it, when one row does" do
    name = fn key, options ->
      RuleRows.name(%{"check" => key, "options" => Map.put(options, "path", @title)})
    end

    assert name.("rule.holds", %{"texts" => ["tea"]}) == "Holds every one of these texts"
    assert name.("rule.length", %{"least" => 1, "most" => 9}) == nil
    assert RuleRows.name(%{"check" => "text.links"}) == nil
  end

  test "each row is a check, and the check is the same row again" do
    pairs = [
      {row("holds", @title, "Blue\nMugs"),
       check("rule.holds", %{"path" => @title, "texts" => ["Blue", "Mugs"]})},
      {row("holds_none", @title, "Free"),
       check("rule.holds_none", %{"path" => @title, "texts" => ["Free"]})},
      {row("one_of", @title, "Mugs\nBlue mugs", true),
       check("rule.one_of", %{"path" => @title, "texts" => ["Mugs", "Blue mugs"]}, false)},
      {row("eq", @title, "Mugs"),
       check("rule.value", %{"path" => @title, "op" => "eq", "value" => "Mugs"})},
      {row("words_most", @title, "8"),
       check("rule.length", %{"path" => @title, "unit" => "words", "most" => 8})},
      {row("shape", "steps.write"), check("rule.shape", %{"step" => "write"})},
      {row("acts", "steps.post"), check("rule.called", %{"step" => "post", "called" => true})},
      {row("acts_not", "steps.post"),
       check("rule.called", %{"step" => "post", "called" => false})},
      {row("uses", "steps.write", "media.list"),
       check("rule.used", %{"step" => "write", "tool" => "media.list", "used" => true})},
      {row("uses_not", "steps.write", "media.list"),
       check("rule.used", %{"step" => "write", "tool" => "media.list", "used" => false})}
    ]

    {rows, checks} = Enum.unzip(pairs)
    assert RuleRows.expect(rows) == {:ok, checks}
    assert {:ok, ^checks} = checks |> RuleRows.rows() |> RuleRows.expect()
    assert RuleRows.others(checks) == []
  end

  test "a length with two bounds reads as two rows, and a plugin's check is kept as it is" do
    both =
      check("rule.length", %{"path" => @title, "unit" => "letters", "least" => 5, "most" => 60})

    assert [
             %{"rule" => "letters_least", "value" => "5"},
             %{"rule" => "letters_most", "value" => "60"}
           ] =
             RuleRows.rows([both])

    theirs = check("outside_shop.in_stock", %{"least" => 1})
    assert RuleRows.rows([theirs]) == []
    assert RuleRows.others([both, theirs]) == [theirs]
  end

  test "what a row may look at is said in words, a value the author named as they wrote it" do
    shape = [%{"name" => "refund_ok", "type" => "text", "about" => "Whether to refund"}]
    settings = %{"fields" => shape}

    step = %{
      "id" => "write",
      "name" => "Write it",
      "type" => "ai.extract",
      "settings" => settings
    }

    looks = Map.new(RuleRows.looks([step], nil), fn {words, path} -> {path, words} end)

    assert looks["steps.write"] == "Write it"
    assert looks["steps.write.output.fell_back"] == "Write it · The model it fell back from"
    assert looks["steps.write.output.model"] == "Write it · The model that answered"
    assert looks["steps.write.output.refund_ok"] == "Write it · refund_ok"

    for {_path, words} <- Map.delete(looks, "steps.write.output.refund_ok"),
        do: refute(words =~ "_")
  end

  test "a row that says too little is told by its number" do
    good = row("holds", @title, "Mugs")

    for {bad, said} <- [
          {row("holds", nil, "Mugs"), "Rule 2: say what it looks at."},
          {row("holds", @title, "  \n"), "Rule 2: write the texts, one a line."},
          {row("holds", "steps.write", "Mugs"), "Rule 2: pick a value of the step."},
          {row("acts", "input.url"), "Rule 2: pick a step."},
          {row("words_most", @title, "a few"), "Rule 2: write a whole number."},
          {row("eq", @title, ""), "Rule 2: say what it is compared with."}
        ] do
      assert {:error, why} = RuleRows.expect([good, bad])
      assert unmarked(why) == said
    end
  end
end
