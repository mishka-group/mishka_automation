# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Spelling do
  @moduledoc """
  The check "Grammar and spelling" (`text.spelling`, #336): the text is read by the proofreader of
  its language (`MishkaAutomation.Evals.Proofreader`, the `:proofreaders` kind), and each mistake is
  named with its paragraph. The language is the one named, else the one its letters say, else the
  first language of the site. A language nobody reads is skipped, and said: it is no pass.

  `words` are words the site writes its own way, never a mistake.
  """

  use MishkaAutomation.Evals.Grader,
    key: "text.spelling",
    label: "Grammar and spelling",
    summary: "The text has none of the mistakes its language's proofreader knows.",
    runs_on: [:example, :step],
    profiles: [:standard, :strict],
    pack: "content",
    settings: MishkaAutomation.Evals.Check.Spelling.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Evals.Check.{Read, Texts}
  alias MishkaAutomation.Evals.{Proofreader, Verdict}
  alias MishkaAutomation.Knowledge.Language
  alias MishkaCmsCore.Runtime.Languages

  @kept 20

  defmodule Options do
    @moduledoc "Which value is read, in which language, and the words the site writes its own way."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :path, String.t(),
        default: "output",
        derives: "sanitize(trim) validate(string, not_empty, max_len=200)"

      field :language, String.t(),
        derives: "sanitize(trim, downcase) validate(optional=[string, max_len=20])"

      field :words, list(String.t()),
        default: [],
        derives: "validate(list, max_len=200, each=[string, not_empty, max_len=80])"
    end
  end

  @impl true
  def expects(_options), do: gettext("The text has no spelling or grammar mistake.")

  @impl true
  def grade(%{data: data}, %{path: path} = options, context) do
    case Read.value(data, path) do
      {:ok, value} -> value |> Texts.parts() |> Read.known(&judged(&1, options, context))
      {:none, missing} -> missing
    end
  end

  defp judged(parts, options, context) do
    text = Enum.map_join(parts, "\n", & &1.text)

    language =
      options.language || Language.of_script(text) || Languages.primary(context[:site_id])

    case Proofreader.of(language) do
      _any when text == "" -> Verdict.skipped(gettext("There is no text to read."))
      nil -> Verdict.skipped(nobody(language), evidence: %{"language" => language})
      reader -> parts |> mistakes(reader, options.words) |> said(language)
    end
  end

  defp nobody(language),
    do:
      plain("default", gettext_noop("No checker reads this language ({$language})."),
        language: language
      )

  defp mistakes(parts, reader, words) do
    known = MapSet.new(words, &String.downcase/1)

    for %{where: where, text: text} <- parts,
        %{found: found, said: said} <- reader.read(text),
        String.downcase(found) not in known,
        do: %{"said" => said, "where" => where}
  end

  defp said([], language),
    do: Verdict.pass(gettext("It found no mistake."), evidence: %{"language" => language})

  defp said(mistakes, language) do
    count = length(mistakes)

    Verdict.fail(
      gettext(
        ".input {$count :number}\n.match $count\none {{It found 1 mistake.}}\n* {{It found {$count} mistakes.}}",
        count: count
      ),
      measure: count,
      evidence: %{"language" => language, "problems" => Enum.take(mistakes, @kept)}
    )
  end
end
