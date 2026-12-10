# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JoinRule.Script do
  @moduledoc """
  The core join rule `script` (#94): a together or for-each group is done when a short Lua
  expression, written in the group's Done when, says true. The expression reads the gate's counts
  as globals, `total`, `needed`, `ok`, `refused`, `failed` and `open`, and answers true or false.
  `ok` counts every branch that finished well, the ones a person refused among them (`refused`),
  so `ok - refused` is the branches that succeeded and nobody refused:

      ok >= 2 and failed == 0
      ok - refused >= 2
      ok * 2 > total

  It is kept in the group's `join_options` as `expression`. When every branch ended and it still
  says false, the group fails, so its failure path runs.

  It runs under the gate's row lock (`MishkaAutomation.JoinRule`), so it stays pure and fast: it
  is a `MishkaAutomation.Script.Expression`, with that module's sandbox and limits. One that does
  not parse, fails or answers anything but `true` counts as false; the Builder's Audit names one
  that does not parse (`check/1`).

  Writing or changing the expression needs `admin:dashboard:automation:script`
  (`MishkaAutomation.Resources.Validations.ScriptWriter`).
  """
  use MishkaAutomation.JoinRule,
    key: "script",
    label: "A Lua expression",
    summary: "Done once a short Lua expression over the counts says true."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Script.Expression

  @counts [:total, :needed, :ok, :refused, :failed, :open]

  @impl true
  def met?(counts, options), do: options |> expression() |> holds?(counts)

  @impl true
  def unmet(_counts, _options), do: :failed

  @doc """
  Whether `expression` is one Lua expression this rule can run: `:ok`, or `{:error, sentence}`
  when it is empty, too long or does not parse.
  """
  @spec check(String.t() | nil) :: :ok | {:error, String.t()}
  def check(expression) do
    case Expression.check(expression) do
      :ok ->
        :ok

      {:error, :empty} ->
        {:error, gettext("The Done when expression is empty.")}

      {:error, :too_long} ->
        {:error,
         gettext(
           "A Done when expression is at most %{count} characters, with no Lua comment (--).",
           count: Expression.longest()
         )}

      {:error, :unreadable} ->
        {:error, gettext("The Done when expression is not one Lua expression.")}
    end
  end

  @doc "Whether `expression` says true for `counts`; false for one `check/1` refuses."
  @spec holds?(String.t() | nil, map()) :: boolean()
  def holds?(expression, counts),
    do:
      Expression.run(expression, Enum.map(@counts, &{&1, Map.get(counts, &1, 0)})) == {:ok, true}

  @doc """
  The calls in `expression` it may not make (`MishkaAutomation.Script.Expression.refused_calls/1`).
  `:error` when it does not parse, which `check/1` says.
  """
  @spec refused_calls(String.t()) :: {:ok, [MishkaAutomation.Script.refused_call()]} | :error
  defdelegate refused_calls(expression), to: Expression

  defp expression(%{"expression" => expression}), do: expression

  defp expression(_options), do: nil
end
