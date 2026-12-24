# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.HoldsNone do
  @moduledoc """
  The rule "It holds none of these" (`rule.holds_none`): the text at `path` holds none of `texts`,
  whatever its capital letters: words a post never uses, a promise a reply never makes.
  """

  use MishkaAutomation.Evals.Grader,
    key: "rule.holds_none",
    label: "It holds none of these",
    summary: "The text holds none of the words or phrases you name.",
    runs_on: [:example, :step],
    settings: MishkaAutomation.Evals.Check.Holds.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Check.{Holds, Read}
  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: data}, %{path: path, texts: texts}, _context) do
    case Read.text(data, path) do
      {:ok, text} ->
        opts = [evidence: %{path: path, found: Read.short(text), texts: texts}]

        case Enum.find(texts, &Holds.within?(text, &1)) do
          nil ->
            Verdict.pass(
              gettext("{$name} holds none of {$texts}.",
                name: Read.name(path),
                texts: Holds.listed(texts)
              ),
              opts
            )

          found ->
            Verdict.fail(
              gettext("{$name} holds \"{$text}\".", name: Read.name(path), text: found),
              opts
            )
        end

      {:none, missing} ->
        missing
    end
  end

  @impl true
  def expects(%{path: path, texts: texts}),
    do:
      gettext("{$name} holds none of {$texts}.",
        name: Read.name(path),
        texts: Holds.listed(texts)
      )
end
