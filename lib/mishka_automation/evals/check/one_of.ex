# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.OneOf do
  @moduledoc """
  The rule "One of a list" (`rule.one_of`): the value at `path` is one of `texts`, whatever its
  capital letters.
  """

  use MishkaAutomation.Evals.Grader,
    key: "rule.one_of",
    label: "One of a list",
    summary: "The value is one of those you name.",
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
        said = gettext("{$name} is \"{$found}\".", name: Read.name(path), found: Read.short(text))

        case plain(text) in Enum.map(texts, &plain/1) do
          true ->
            Verdict.pass(said, opts)

          false ->
            Verdict.fail(
              said <> " " <> gettext("It is none of {$texts}.", texts: Holds.listed(texts)),
              opts
            )
        end

      {:none, missing} ->
        missing
    end
  end

  defp plain(text), do: text |> String.trim() |> String.downcase()

  @impl true
  def short(%{evidence: %{"found" => found}, status: :fail}) when is_binary(found),
    do: String.slice(found, 0, 24)

  def short(_verdict), do: nil

  @impl true
  def expects(%{path: path, texts: texts}),
    do:
      gettext("{$name} is one of {$texts}.",
        name: Read.name(path),
        texts: Holds.listed(texts)
      )
end
