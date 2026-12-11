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

  alias Lua.AST.{Expr, Statement, Walker}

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
           expression |> returned() |> MishkaAutomation.Script.chunk() do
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

  @doc """
  The names `expression` reads that it is not handed: neither in `known` (the globals its place
  gives it) nor a Lua global (`MishkaAutomation.Script.standard_names/0`). Each once, in the order
  written, with the expression's own line. A name the expression binds itself (a parameter of a
  function written in it, or a local or a loop's name inside one) is never counted, wherever it is
  read: an expression has no scope of its own, so this stays a warning's guess, never a refusal.
  `:error` when it does not parse, which `check/1` says.
  """
  @spec unknown_names(String.t(), [String.t()]) ::
          {:ok, [%{name: String.t(), line: pos_integer() | nil}]} | :error
  def unknown_names(expression, known) when is_binary(expression) do
    case Lua.Parser.parse_structured(returned(expression)) do
      {:ok, chunk} ->
        {read, bound} = Walker.reduce(chunk, {[], MapSet.new()}, &named/2)
        given = known |> MapSet.new() |> MapSet.union(MishkaAutomation.Script.standard_names())

        found =
          for {name, line} <- Enum.reverse(read),
              not MapSet.member?(given, name),
              not MapSet.member?(bound, name),
              do: %{name: name, line: line && line - 1}

        {:ok, Enum.uniq_by(found, & &1.name)}

      {:error, _errors} ->
        :error
    end
  end

  defp named(%Expr.Var{name: name, meta: meta}, {read, bound}),
    do: {[{name, line(meta)} | read], bound}

  defp named(%Expr.Function{params: params}, acc), do: bind(acc, params)
  defp named(%Statement.Local{names: names}, acc), do: bind(acc, names)

  defp named(%Statement.LocalFunc{name: name, params: params}, acc),
    do: bind(acc, [name | params])

  defp named(%Statement.ForNum{var: var}, acc), do: bind(acc, [var])
  defp named(%Statement.ForIn{vars: vars}, acc), do: bind(acc, vars)
  defp named(_node, acc), do: acc

  defp bind({read, bound}, names),
    do: {read, Enum.reduce(names, bound, &if(is_binary(&1), do: MapSet.put(&2, &1), else: &2))}

  defp line(%{start: %{line: line}}), do: line
  defp line(_meta), do: nil

  defp returned(expression), do: "return (\n" <> expression <> "\n)"

  defp function(expression, names) do
    code =
      "return function(" <>
        Enum.map_join(names, ", ", &to_string/1) <> ")\nreturn (\n" <> expression <> "\n)\nend"

    with {:ok, chunk} <- MishkaAutomation.Script.chunk(code) do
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
