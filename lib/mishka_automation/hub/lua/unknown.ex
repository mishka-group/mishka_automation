# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Lua.Unknown do
  @moduledoc """
  The sentence of a script of the hub that called a name `cms` does not hold.

  A tool the caller may not call has no path under `cms` (`MishkaAutomation.Hub.Lua.Api`), so
  `cms.blog.blog_post.create{…}` fails with the VM's "attempt to call a nil value", which reads
  the same as a typing mistake. `sentence/4` answers the hub's own words in its place, those a
  direct call gets (`MishkaAutomation.Hub.Error.no_tool/0`), with the name as the script wrote it.
  They are the same for a name that is not there and for one that is closed, as only the caller's
  own surface is read, so they tell nobody which tools exist. A tool of the caller's that has no
  path because it asks a person first is named with the `hub.call` that reaches it.

  It reads the code after the script failed (`Lua.Parser.parse_structured/1`), so nothing changes
  while a script runs: a missing name is still nil to an `if`, `pairs` walks what it walked, and
  an error a `pcall` caught stays the VM's own. A name the code builds (`cms[area].create`) and a
  local that is set more than once are not followed: the VM's words stay.

      Unknown.sentence(%{"error_kind" => "call_nil", "line" => 1, "message" => …},
        "return cms.blog.blog_post.create{}", spaces, caller)
      #=> "The script failed at cms.blog.blog_post.create. No tool of this name is open to you here: …"
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Lua.AST.{Expr, Statement, Walker}
  alias MishkaAutomation.Hub.{Caller, Catalog, Error, Rules}
  alias MishkaAutomation.Hub.Lua.Docs

  # The VM says the name it failed on, then what that was read from when it has a name too.
  @on ~r/\(\w+ '([^']+)'(?: on \w+ '([^']+)')?\)/
  @name_letters 200

  @typedoc "A name of the code: its parts, and the line of its first one."
  @type name :: {[String.t()], pos_integer() | nil}

  @doc """
  The sentence of the VM's error `vars` (its `error_kind`, `line` and `message`) in `code`, run
  with the namespaces `spaces` of `caller`; nil when no missing name under `cms` made it.
  """
  @spec sentence(map(), String.t(), Docs.branch(), Caller.t()) :: String.t() | nil
  def sentence(%{"error_kind" => kind, "message" => message} = vars, code, spaces, caller)
      when kind in ["call_nil", "index_non_table"] and is_binary(message) do
    with [_all | on] <- Regex.run(@on, message),
         {:ok, chunk} <- Lua.Parser.parse_structured(code),
         {written, path} <- failed_at(chunk, kind, on, vars["line"], spaces) do
      plain("default", gettext_noop("The script failed at {$name}. {$why}"),
        name: written |> Enum.join(".") |> String.slice(0, @name_letters),
        why: why(Enum.join(path, "."), caller)
      )
    else
      _not_a_missing_name -> nil
    end
  end

  def sentence(_vars, _code, _spaces, _caller), do: nil

  # Of the names the VM's words fit, those nearest to its line, and only when `cms` misses them all.
  defp failed_at(chunk, kind, on, line, spaces) do
    locals = locals(chunk)

    fitting =
      for {written, at} <- names(chunk),
          failed <- failed_parts(kind, written),
          List.starts_with?(Enum.reverse(failed), on),
          do: {away(at, line), written, failed}

    nearest = fitting |> Enum.map(&elem(&1, 0)) |> Enum.min(fn -> nil end)
    there = for {^nearest, written, failed} <- fitting, do: {written, failed}

    with true <- there != [] and Enum.all?(there, &missing?(elem(&1, 1), locals, spaces)) do
      {written, _failed} = Enum.max_by(there, &length(elem(&1, 0)))
      {written, followed(written, locals)}
    end
  end

  defp away(at, line) when is_integer(at) and is_integer(line), do: abs(at - line)
  defp away(_at, _line), do: 0

  # A call fails on its whole name, a read on what stands before one of its dots.
  defp failed_parts("call_nil", written), do: [written]

  defp failed_parts("index_non_table", written),
    do: for(count <- 1..(length(written) - 1)//1, do: Enum.take(written, count))

  defp missing?(failed, locals, spaces) do
    root = Docs.root()

    case followed(failed, locals) do
      [^root | [_part | _parts] = parts] -> absent?(spaces, parts)
      _another_name -> false
    end
  end

  defp absent?(branch, [part]) when is_map(branch), do: not is_map_key(branch, part)

  defp absent?(branch, [part | parts]) when is_map(branch),
    do: branch |> Map.get(part) |> absent?(parts)

  defp absent?(_a_tool_or_nil, _parts), do: false

  # A name with the locals of the code that stand for another one written out: after
  # `local posts = cms.blog.blog_post`, `posts.create` is `cms.blog.blog_post.create`.
  defp followed([first | parts], locals) do
    case Map.pop(locals, first) do
      {nil, _locals} -> [first | parts]
      {[_ | _] = name, others} -> followed(name, others) ++ parts
      {:set, _locals} -> [nil | parts]
    end
  end

  # Each name the code sets: the dotted name it stands for when it is set once, else `:set`.
  defp locals(chunk) do
    chunk
    |> Walker.reduce([], &(set(&1) ++ &2))
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn
      {name, [{[_ | _] = parts, _line}]} -> {name, parts}
      {name, _values} -> {name, :set}
    end)
  end

  defp set(%Statement.Local{names: names, values: values}),
    do: named(names, values || [])

  defp set(%Statement.Assign{targets: targets, values: values}) do
    targets
    |> Enum.map(fn
      %Expr.Var{name: name} -> name
      _a_field -> nil
    end)
    |> named(values)
    |> Enum.reject(&match?({nil, _value}, &1))
  end

  defp set(%Statement.LocalFunc{name: name, params: params}), do: taken([name | params])
  defp set(%Statement.FuncDecl{name: [name], params: params}), do: taken([name | params])
  defp set(%Statement.FuncDecl{params: params}), do: taken(params)
  defp set(%Statement.ForNum{var: var}), do: taken([var])
  defp set(%Statement.ForIn{vars: vars}), do: taken(vars)
  defp set(%Expr.Function{params: params}), do: taken(params)
  defp set(_node), do: []

  defp taken(names), do: for(name <- names, do: {name, nil})

  defp named(names, values) do
    names
    |> Enum.with_index()
    |> Enum.map(fn {name, at} -> {name, values |> Enum.at(at) |> dotted()} end)
  end

  @spec names(struct()) :: [name()]
  defp names(chunk) do
    chunk
    |> Walker.reduce([], fn node, names -> [called(node) | names] end)
    |> Enum.reject(&is_nil/1)
  end

  defp called(%Expr.Call{func: func}), do: dotted(func)

  defp called(%Expr.MethodCall{object: object, method: method}),
    do: object |> dotted() |> deeper(method)

  defp called(node), do: dotted(node)

  defp dotted(%Expr.Var{name: name, meta: %{start: %{line: line}}}), do: {[name], line}
  defp dotted(%Expr.Var{name: name}), do: {[name], nil}
  defp dotted(%Expr.Property{table: table, field: field}), do: table |> dotted() |> deeper(field)

  defp dotted(%Expr.Index{table: table, key: %Expr.String{value: key}}),
    do: table |> dotted() |> deeper(key)

  defp dotted(_other), do: nil

  defp deeper({parts, line}, part), do: {parts ++ [part], line}
  defp deeper(nil, _part), do: nil

  # What the caller may call by its name alone is the caller's own to know; every other name is
  # answered as a direct call of it is.
  defp why(path, caller) do
    set = Rules.of(caller.site_id)

    caller
    |> Catalog.for(caller.group)
    |> Enum.find(&(Docs.path(&1.name) == path and Rules.verdict(set, &1, caller).cap == :ask))
    |> case do
      nil ->
        Error.no_tool()

      tool ->
        plain(
          "default",
          gettext_noop(
            "This tool asks a person first, so it has no name under cms. Call it with hub.call(\"{$tool}\", \\{ … \\}): the script then stops there and a person decides."
          ),
          tool: tool.name
        )
    end
  end
end
