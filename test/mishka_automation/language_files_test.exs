# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LanguageFilesTest do
  @moduledoc """
  The package ships its words in English alone: the translations live in the CMS that hosts it, which
  collects every sentence of `MishkaCmsCore.Gettext`. A language file in `lib` or `priv` is red, and so
  is a sentence in a script of its own (Arabic, Hebrew, Cyrillic, Greek, the scripts of Asia) in the
  code. A sentence in another language of the Latin script is not found here.

  Sample text is no translation: the cases of the shipped evals, the kits under `lib/**/test` and a
  doctest's line may be in any language. Nor are the words a captured page is searched for ("Skip to content", "page not
  found"), which nobody is shown.
  """
  use ExUnit.Case, async: true

  @files "{lib,priv}/**/*.{po,pot,mo}"
  @json "{lib,priv}/**/{gettext,i18n,lang,languages,locale,locales,translations}/**/*.{json,yml,yaml}"
  @samples [
    "lib/mishka_automation/ai/evals/shipped/",
    "lib/mishka_automation/test/",
    "lib/mishka_automation/knowledge/cleaner/frame_words.ex",
    "lib/mishka_automation/knowledge/worth.ex"
  ]

  # Two words of one script in a row: one letter or a sign in a pattern is no sentence.
  @spaced "[\\p{Arabic}\\p{Hebrew}\\p{Cyrillic}\\p{Greek}\\p{Devanagari}\\p{Thai}\\p{Hangul}]{2,}"
  @unspaced "[\\p{Han}\\p{Hiragana}\\p{Katakana}]{4,}"

  # credo:disable-for-next-line Jump.CredoChecks.VacuousTest
  test "lib and priv hold no language file" do
    assert Path.wildcard(@files) ++ Path.wildcard(@json) == []
  end

  test "the code holds no sentence in another script" do
    assert [_ | _] = files = Path.wildcard("lib/**/*.{ex,exs,heex,js,css}")

    found =
      for file <- files,
          not String.starts_with?(file, @samples),
          {line, number} <- file |> File.stream!() |> Stream.with_index(1),
          not String.contains?(line, "iex>"),
          foreign?(line),
          do: "#{file}:#{number}"

    assert found == []
  end

  test "it finds a sentence, and no sign, letter or word alone" do
    for text <- ["سياسة الاسترداد", "מדיניות החזרים", "Политика возврата", "退款政策说明"],
        do: assert(foreign?(text), text)

    for text <- ["[.!?؟。]", "[\"ال\"]", "→ ✓ · «»", "Zürich, naïve", "μ"],
        do: refute(foreign?(text), text)
  end

  defp foreign?(text), do: String.match?(text, ~r/#{@spaced}[\s،,]+#{@spaced}|#{@unspaced}/u)
end
