# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Holds do
  @moduledoc """
  The rule "It holds a text" (`rule.holds`): the text at `path` holds each of `texts`, whatever its
  capital letters.
  """

  use MishkaAutomation.Evals.Grader,
    key: "rule.holds",
    label: "It holds a text",
    summary: "The text holds every word or phrase you name.",
    runs_on: [:example, :step],
    settings: MishkaAutomation.Evals.Check.Holds.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: data}, %{path: path, texts: texts}, _context) do
    case Read.text(data, path) do
      {:ok, text} ->
        opts = [evidence: %{path: path, found: Read.short(text), texts: texts}]

        case Enum.reject(texts, &within?(text, &1)) do
          [] ->
            Verdict.pass(
              gettext("{$name} holds {$texts}.", name: Read.name(path), texts: listed(texts)),
              opts
            )

          [missing | _rest] ->
            Verdict.fail(
              gettext("{$name} does not hold \"{$text}\".", name: Read.name(path), text: missing),
              opts
            )
        end

      {:none, missing} ->
        missing
    end
  end

  @impl true
  def expects(%{path: path, texts: texts}),
    do: gettext("{$name} holds {$texts}.", name: Read.name(path), texts: listed(texts))

  @doc """
  Whether `text` holds `part`, whatever their capital letters.

      iex> MishkaAutomation.Evals.Check.Holds.within?("The Refund takes 14 days", "refund")
      true
  """
  @spec within?(String.t(), String.t()) :: boolean()
  def within?(text, part), do: String.contains?(String.downcase(text), String.downcase(part))

  @doc "Texts as a sentence lists them, each in quotes."
  @spec listed([String.t()]) :: String.t()
  def listed(texts), do: Enum.map_join(texts, ", ", &"\"#{&1}\"")
end

defmodule MishkaAutomation.Evals.Check.Holds.Options do
  @moduledoc "The options of the rules about texts: the `path` and the `texts`."
  use GuardedStruct

  guardedstruct do
    field :path, String.t(),
      enforce: true,
      derives:
        "sanitize(trim) validate(string, max_len=200, regex=^[A-Za-z0-9_-]+(\\.[A-Za-z0-9_-]+)*$)"

    field :texts, list(String.t()),
      enforce: true,
      derives: "validate(list, not_empty, max_len=50)"
  end
end
