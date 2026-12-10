# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Script.Expression do
  @moduledoc """
  One short Lua expression that answers true or false (#94): the group's Lua Done when
  (`MishkaAutomation.JoinRule.Script`) and the Lua loop's "go round again while"
  (`MishkaAutomation.PipeKind.ScriptLoop`, run by its pipe's made `condition` step) both run here.

  It stays pure and fast, as a join rule must under the gate's row lock: a fresh Lua VM with the
  `lua` sandbox on, nothing of Automation or Ash to call, at most 1,000 instructions, 1 KB
  strings and 20 nested calls, and an expression of at most 500 characters with no comment
  (`--`, which would end the expression early). The caller names the globals it reads, in order,
  with their values: a number, text, a boolean, nil, or plain data (maps and lists become tables,
  a copy the expression cannot change anything of the run through).

  The expression alone parses as one value, so wrapping it in a function cannot run anything
  outside the function: the chunk only makes the function, and the call is the protected one.
  """

  @instructions 1000
  @string_bytes 1024
  @call_depth 20
  @longest 500

  @typedoc "Why an expression cannot run: empty, too long (or with a comment), or not one expression."
  @type unfit :: :empty | :too_long | :unreadable

  @doc "The most characters an expression may have."
  @spec longest() :: pos_integer()
  def longest, do: @longest

  @doc "Whether `expression` is one Lua expression that may run: `:ok`, or why not."
  @spec check(String.t() | nil) :: :ok | {:error, unfit()}
  def check(expression) when is_binary(expression) and expression != "" do
    case byte_size(expression) <= @longest and not String.contains?(expression, "--") and
           expression |> returned() |> Lua.parse_chunk() do
      false -> {:error, :too_long}
      {:ok, _chunk} -> :ok
      {:error, _exception} -> {:error, :unreadable}
    end
  end

  def check(_expression), do: {:error, :empty}

  @doc """
  What `expression` answers with `globals` (`[{name, value}]`, the names it may read): `{:ok,
  true}` only when it answers `true`, `{:ok, false}` for any other answer, `{:error, unfit}` for
  one `check/1` refuses, and `{:error, exception}` when it raised, called what the sandbox
  refuses or ran past its limits.
  """
  @spec run(String.t() | nil, [{atom() | String.t(), term()}]) ::
          {:ok, boolean()} | {:error, unfit() | Exception.t()}
  def run(expression, globals) do
    with :ok <- check(expression),
         {:ok, function, lua} <- function(expression, Enum.map(globals, &elem(&1, 0))),
         {args, lua} <- encoded(lua, Enum.map(globals, &elem(&1, 1))),
         {:ok, answer, _lua} <- Lua.call_function(lua, function, args) do
      {:ok, match?([true | _rest], answer)}
    else
      {:error, reason, _lua} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  The calls in `expression` it may not make (`MishkaAutomation.Script.refused_calls/2`): it may
  call nothing of Automation, nor what the `lua` sandbox refuses. Each line is the expression's
  own. `:error` when it does not parse, which `check/1` says.
  """
  @spec refused_calls(String.t()) :: {:ok, [MishkaAutomation.Script.refused_call()]} | :error
  def refused_calls(expression) when is_binary(expression) do
    with {:ok, found} <- MishkaAutomation.Script.refused_calls(returned(expression), []) do
      {:ok, Enum.map(found, &%{&1 | line: &1.line && &1.line - 1})}
    end
  end

  defp returned(expression), do: "return (\n" <> expression <> "\n)"

  defp function(expression, names) do
    code =
      "return function(" <>
        Enum.map_join(names, ", ", &to_string/1) <> ")\nreturn (\n" <> expression <> "\n)\nend"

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

  defp encoded(lua, values) do
    {args, lua} =
      Enum.reduce(values, {[], lua}, fn value, {args, lua} ->
        {arg, lua} = Lua.encode!(lua, value)
        {[arg | args], lua}
      end)

    {Enum.reverse(args), lua}
  end
end
