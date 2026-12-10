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

  It runs under the gate's row lock (`MishkaAutomation.JoinRule`), so it stays pure and fast: a
  fresh Lua VM with the sandbox on, nothing of Automation or Ash to call, at most 1,000
  instructions, 1 KB strings and 20 nested calls, and an expression of at most 500 characters with no comment (`--`, which would end the expression
  early). One
  that does not parse, fails or answers anything but `true` counts as false; the Builder's Audit
  names one that does not parse (`check/1`).

  Writing or changing the expression needs `admin:dashboard:automation:script`
  (`MishkaAutomation.Resources.Validations.ScriptWriter`).
  """
  use MishkaAutomation.JoinRule,
    key: "script",
    label: "A Lua expression",
    summary: "Done once a short Lua expression over the counts says true."

  use Gettext, backend: MishkaCmsCore.Gettext

  @instructions 1000
  @string_bytes 1024
  @call_depth 20
  @longest 500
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
  def check(expression) when is_binary(expression) and expression != "" do
    case byte_size(expression) <= @longest and not String.contains?(expression, "--") and
           parsed(expression) do
      false ->
        {:error,
         gettext(
           "A Done when expression is at most %{count} characters, with no Lua comment (--).",
           count: @longest
         )}

      {:ok, _chunk} ->
        :ok

      {:error, _exception} ->
        {:error, gettext("The Done when expression is not one Lua expression.")}
    end
  end

  def check(_expression), do: {:error, gettext("The Done when expression is empty.")}

  @doc "Whether `expression` says true for `counts`; false for one `check/1` refuses."
  @spec holds?(String.t() | nil, map()) :: boolean()
  def holds?(expression, counts) do
    with :ok <- check(expression),
         {:ok, function, lua} <- function(expression),
         {:ok, [true | _rest], _lua} <-
           Lua.call_function(lua, function, Enum.map(@counts, &Map.get(counts, &1, 0))) do
      true
    else
      _no -> false
    end
  end

  @doc """
  The calls in `expression` it may not make (`MishkaAutomation.Script.refused_calls/2`): it may
  call nothing of Automation, nor the system, files, other code or the debugger. Each line is the
  expression's own. `:error` when it does not parse, which `check/1` says.
  """
  @spec refused_calls(String.t()) :: {:ok, [MishkaAutomation.Script.refused_call()]} | :error
  def refused_calls(expression) when is_binary(expression) do
    with {:ok, found} <- MishkaAutomation.Script.refused_calls(returned(expression), []) do
      {:ok, Enum.map(found, &%{&1 | line: &1.line && &1.line - 1})}
    end
  end

  # The expression alone parses as one value, so wrapping it in a function cannot run anything
  # outside the function: the chunk only makes the function, and the call is the protected one.
  defp parsed(expression), do: expression |> returned() |> Lua.parse_chunk()

  defp returned(expression), do: "return (\n" <> expression <> "\n)"

  defp function(expression) do
    code =
      "return function(" <>
        Enum.map_join(@counts, ", ", &Atom.to_string/1) <>
        ")\nreturn (\n" <> expression <> "\n)\nend"

    with {:ok, chunk} <- Lua.parse_chunk(code) do
      lua =
        Lua.new(
          max_instructions: @instructions,
          max_string_bytes: @string_bytes,
          max_call_depth: @call_depth
        )

      {[function], lua} = Lua.eval!(lua, chunk, decode: false)
      {:ok, function, lua}
    end
  end

  defp expression(%{"expression" => expression}), do: expression

  defp expression(_options), do: nil
end
