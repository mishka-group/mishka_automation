# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.SentencesTest do
  @moduledoc """
  What a suite's numbers read as (#328): the sentences of the plan on #25, word by word, one for
  each size of a suite, and none of the words of statistics in any of them.
  """

  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Evals.Sentences

  doctest Sentences, import: true

  test "one version, by how many examples it has" do
    for {passing, of, said} <- [
          {3, 3, "3 of 3 passed. Three examples show that it can work, not how often."},
          {6, 6,
           "6 of 6 passed. Six examples are few: expect it to work at least 6 times in 10."},
          {11, 12, "11 of 12 passed. On similar work expect between 6 and 10 in 10."},
          {27, 30, "27 of 30 passed. On similar work expect between 74 and 97 in 100."}
        ] do
      assert unmarked(Sentences.range(passing, of, "work")) == said
    end

    assert unmarked(Sentences.range(37, 40, "questions")) ==
             "37 of 40 passed. On similar questions expect between 80 and 97 in 100."
  end

  test "two versions, by how many examples were compared" do
    for {broke, fixed, of, said} <- [
          {1, 0, 3,
           "1 got worse, 0 got better. Three examples are too few to tell a change from luck."},
          {0, 2, 6,
           "2 got better, 0 got worse. It looks better, but 6 examples cannot prove it."},
          {1, 6, 12,
           "6 got better, 1 got worse. It looks better, but 12 examples cannot prove it."},
          {0, 1, 30, "1 got better, 0 got worse. That can be luck."},
          {2, 1, 30, "2 got worse, 1 got better. That can be luck."},
          {6, 0, 12, "6 got worse, 0 got better. That is unlikely to be luck."},
          {8, 1, 30, "8 got worse, 1 got better. That is unlikely to be luck."},
          {7, 1, 30,
           "7 got worse, 1 got better. It looks worse, but 30 examples cannot prove it. Look at the 7."}
        ] do
      assert unmarked(Sentences.comparison(broke, fixed, of)) == said
    end
  end

  test "what was left out is counted with why" do
    assert unmarked(Sentences.left_out(%{"checks" => 4, "new" => 1})) ==
             "Not compared: 5 (1 new since, 4 checked in another way)."

    assert Sentences.left_out(%{}) == nil
  end

  test "the bar is said for sure only when the examples say so" do
    assert unmarked(Sentences.bar(9, 10, 90)) == "90% passed here, and the bar is 90%."
    assert unmarked(Sentences.bar(12, 12, 90)) == "100% passed here, and the bar is 90%."
    assert unmarked(Sentences.bar(10, 30, 90)) == "It is under its bar of 90%."

    assert unmarked(Sentences.bar(8, 10, 90)) ==
             "It is under its bar of 90%, but 10 examples cannot prove it."

    assert Sentences.bar(0, 0, 90) == nil
    assert unmarked(Sentences.bar(5, 6, 100)) == "Every case must pass, and 1 did not."
    assert unmarked(Sentences.bar(4, 6, 100)) == "Every case must pass, and 2 did not."
  end

  test "no sentence uses the words of statistics" do
    said =
      for of <- 0..45, passing <- 0..of, reduce: [Sentences.luck()] do
        said ->
          [
            Sentences.range(passing, of, "work"),
            Sentences.bar(passing, of, 90) || "",
            Sentences.comparison(passing, of - passing, of),
            Sentences.comparison(of - passing, 0, of) | said
          ]
      end

    assert Enum.filter(said, &(&1 =~ ~r/\b(tests?|intervals?|p-values?|significan\w*)\b/i)) == []
  end

  test "neither does any text of the suite's page, its reports and its gates" do
    files =
      Path.wildcard("lib/mishka_automation_web/evals/*.ex") ++
        Path.wildcard("lib/mishka_automation/evals/**/*.ex") ++
        Path.wildcard("lib/mishka_automation/knowledge/eval/*.ex") ++
        ~w(lib/mishka_automation_web/live/admin/dashboard/evals/suite.ex
           lib/mishka_automation_web/templates/eval_cases.ex
           lib/mishka_automation_web/templates/eval_runs.ex)

    assert length(files) > 20

    shown =
      for file <- files,
          {:gettext, meta, [text | _rest]} when is_binary(text) <- calls(file),
          text =~ ~r/\b(test|interval|p-value)\b/i,
          do: {file, meta[:line], text}

    assert shown == []
  end

  defp calls(file) do
    file
    |> File.read!()
    |> Code.string_to_quoted!()
    |> Macro.prewalker()
    |> Enum.filter(&match?({_name, _meta, [_first | _rest]}, &1))
  end
end
