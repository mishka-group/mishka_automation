# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JoinRule.Script do
  @moduledoc """
  The core join rule `script` (#94, #127): a together or for-each group is done when a short
  expression, written in the group's Done when, says true. The expression reads the gate's counts
  as globals, `total`, `needed`, `ok`, `refused`, `failed` and `open`, and answers true or false.
  `ok` counts every branch that finished well, the ones a person refused among them (`refused`),
  so `ok - refused` is the branches that succeeded and nobody refused:

      ok >= 2 and failed == 0
      ok - refused >= 2
      ok * 2 > total

  It is kept in the group's `join_options` as `expression`, with the key of its script language
  as `language` (`MishkaAutomation.ScriptLanguages`; none is Lua). When every branch ended and it
  still says false, the group fails, so its failure path runs.

  It runs under the gate's row lock (`MishkaAutomation.JoinRule`), so it stays pure and fast: only
  a language with an expression (`MishkaAutomation.ScriptLanguage` `expression/3`) runs it, with
  that language's sandbox and limits (Lua's is `MishkaAutomation.Script.Expression`). One that
  does not parse, fails or answers anything but `true` counts as false; the Builder's Audit names
  one that does not parse (`check/2`).

  Writing or changing the expression needs its language's permission, Lua's
  `admin:dashboard:automation:script` (`MishkaAutomation.Resources.Validations.ScriptWriter`).
  """
  use MishkaAutomation.JoinRule,
    key: "script",
    label: "An expression",
    summary: "Done once a short expression over the counts says true."

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.ScriptLanguages

  @counts [:total, :needed, :ok, :refused, :failed, :open]

  @impl true
  def met?(counts, options), do: options |> expression() |> holds?(counts, language(options))

  @impl true
  def unmet(_counts, _options), do: :failed

  @doc """
  Whether `expression`, in the language of `language` (none is Lua), is one expression this rule
  can run: `:ok`, or `{:error, sentence}` when it is empty, too long, does not parse, or its
  language is not installed.
  """
  @spec check(String.t() | nil, String.t() | nil) :: :ok | {:error, String.t()}
  def check(expression, language \\ nil) do
    case ScriptLanguages.check(language, expression) do
      :ok ->
        :ok

      {:error, :empty} ->
        {:error, gettext("The Done when expression is empty.")}

      {:error, :too_long} ->
        {:error, too_long(language)}

      {:error, :unreadable} ->
        {:error,
         plain(
           "default",
           gettext_noop("The Done when expression is not one {$language} expression."),
           language: ScriptLanguages.label(language)
         )}

      {:error, :unknown_language} ->
        {:error,
         plain("default", gettext_noop("No script language {$language} is installed."),
           language: language
         )}
    end
  end

  defp too_long(language) do
    case ScriptLanguages.key(language) == ScriptLanguages.default() do
      true ->
        plain(
          "default",
          gettext_noop(
            "A Done when expression is at most {$count} characters, with no Lua comment (--)."
          ),
          count: ScriptLanguages.longest(language)
        )

      false ->
        plain("default", gettext_noop("A Done when expression is at most {$count} characters."),
          count: ScriptLanguages.longest(language)
        )
    end
  end

  @doc """
  Whether `expression`, in the language of `language`, says true for `counts`; false for one
  `check/2` refuses.
  """
  @spec holds?(String.t() | nil, map(), String.t() | nil) :: boolean()
  def holds?(expression, counts, language \\ nil) do
    globals = Enum.map(@counts, &{&1, Map.get(counts, &1, 0)})
    ScriptLanguages.expression(language, expression, globals) == {:ok, true}
  end

  @doc """
  The calls in `expression`, in the language of `language`, it may not make
  (`MishkaAutomation.ScriptLanguages.refused_calls/2`). `:error` when it does not parse, which
  `check/2` says.
  """
  @spec refused_calls(String.t(), String.t() | nil) ::
          {:ok, [MishkaAutomation.ScriptLanguage.refused_call()]} | :error
  def refused_calls(expression, language \\ nil),
    do: ScriptLanguages.refused_calls(language, expression)

  defp expression(%{"expression" => expression}), do: expression
  defp expression(_options), do: nil

  defp language(%{"language" => language}), do: language
  defp language(_options), do: nil
end
