# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.ElixirScript.Interpreter do
  @moduledoc """
  Runs a short piece of Elixir a workflow holds (#128) by walking its syntax tree, never by
  compiling or evaluating it: no module is made, no atom is made and nothing outside the closed
  list of `MishkaAutomation.ElixirScript.Allowed` is called.

  ## Reading it

  `parse/1` reads the code with `Code.string_to_quoted/2` and a `static_atoms_encoder` that keeps
  every name the code writes as text (`{:elixir_script_name, "name"}`), so a variable, a call, a
  keyword key or an atom never reaches the atom table.

  ## What it runs

  Numbers, text with interpolation, `true`, `false`, `nil`, lists, tuples and maps; `and`, `or`, `not`,
  `&&`, `||`, `!`, comparisons, arithmetic, `<>`, `++`, `--`, `in`, ranges, `|>` and `=`; `if`,
  `unless`, `case` and `cond`; `fn` and `&` captures of the allowed functions; a map's key by
  `map.key` or `map["key"]`, which is nil when the map has none; and the names the place hands
  in (`globals`). A map the code builds keeps its keys as text (`%{total: 1}` is
  `%{"total" => 1}`), as the run's data does. An atom such as `:desc` is the atom when the VM
  already has it and is no module, else its text.

  ## Its limits

  It runs in a process of its own under `MishkaAutomation.Script.tasks/0`, killed at its time
  limit, with a `max_heap_size` of its memory (counting the text it holds), at most `:steps`
  steps of the walk (each node, and each call of a function it made, is one) and `:depth` nested
  calls. Text it joins is at most 16 KB. A limit reached, a call it may not make and code that
  raises each answer `{:error, %{reason:, limit:, message:}}` with one short sentence.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.ElixirScript.Allowed

  @name :elixir_script_name
  @steps_key {__MODULE__, :steps}
  @depth_key {__MODULE__, :depth}
  @limits_key {__MODULE__, :limits}
  @string_bytes 16_384
  @defaults %{steps: 1000, time_ms: 250, memory_mb: 8, depth: 200}

  @binary [:+, :-, :*, :/, :**, :==, :!=, :===, :!==, :<, :>, :<=, :>=, :++, :--]
  @specials ~w(if unless case cond)

  @typedoc "Why a piece of code stopped: its reason, the limit it reached (or nil) and a sentence."
  @type failure :: %{reason: atom(), limit: atom() | nil, message: String.t()}

  @typedoc "The limits a run takes; each one left out is its default (`defaults/0`)."
  @type limits :: %{
          optional(:steps) => pos_integer(),
          optional(:time_ms) => pos_integer(),
          optional(:memory_mb) => pos_integer(),
          optional(:depth) => pos_integer()
        }

  @doc "The limits a run takes when it is handed none: 1,000 steps, 250 ms, 8 MB, 200 calls deep."
  @spec defaults() :: map()
  def defaults, do: @defaults

  @doc """
  Reads `code` into its syntax tree, every name kept as text: `{:ok, ast}`, or `:error` when it
  is not Elixir. Nothing runs and no atom is made.
  """
  @spec parse(String.t()) :: {:ok, Macro.t()} | :error
  def parse(code) when is_binary(code) do
    encoder = fn name, _meta -> {:ok, {@name, name}} end

    case Code.string_to_quoted(code,
           static_atoms_encoder: encoder,
           existing_atoms_only: true,
           emit_warnings: false,
           columns: false
         ) do
      {:ok, ast} -> {:ok, ast}
      {:error, _reason} -> :error
    end
  end

  @doc """
  What `code` answers with `globals` (`[{name, value}]`), as plain data: a map, a list, a number,
  text, `true`, `false` or `nil`. `{:error, :unreadable}` when it is not Elixir, `{:error,
  failure}` when it calls what it may not, reached a limit, raised or answered something that is
  not plain data.
  """
  @spec run(String.t(), [{atom() | String.t(), term()}], limits()) ::
          {:ok, term()} | {:error, :unreadable | failure()}
  def run(code, globals, limits \\ %{}) do
    with {:ok, value} <- answer(code, globals, limits) do
      case plain?(value) do
        true -> {:ok, value}
        false -> {:error, not_plain()}
      end
    end
  end

  @doc """
  What `code` answers with `globals`, whatever it is (`run/3` without the plain data check): an
  expression's answer is read as true only when it is `true`.
  """
  @spec answer(String.t(), [{atom() | String.t(), term()}], limits()) ::
          {:ok, term()} | {:error, :unreadable | failure()}
  def answer(code, globals, limits \\ %{}) do
    limits = Map.merge(@defaults, Map.take(limits || %{}, Map.keys(@defaults)))

    with {:ok, ast} <- readable(code),
         :ok <- allowed(ast) do
      env = Map.new(globals, fn {name, value} -> {to_string(name), value} end)

      task =
        Task.Supervisor.async_nolink(MishkaAutomation.Script.tasks(), fn ->
          walk(ast, env, limits)
        end)

      answered = Task.yield(task, limits.time_ms) || Task.shutdown(task, :brutal_kill)
      ended(answered, limits)
    end
  end

  defp readable(code) do
    case parse(code) do
      {:ok, ast} -> {:ok, ast}
      :error -> {:error, :unreadable}
    end
  end

  defp allowed(ast) do
    case refused_calls(ast) do
      [] -> :ok
      [%{call: call} | _rest] -> {:error, refused(call)}
    end
  end

  # The one place the walk's own stops are read: a limit or a refusal throws, and code that
  # raises is answered with its message, so nothing of the walk reaches the run.
  defp walk(ast, env, limits) do
    Process.flag(:max_heap_size, %{
      size: div(limits.memory_mb * 1_048_576, :erlang.system_info(:wordsize)),
      kill: true,
      error_logger: false,
      include_shared_binaries: true
    })

    Process.put(@steps_key, 0)
    Process.put(@depth_key, 0)
    Process.put(@limits_key, limits)

    try do
      {value, _env} = eval(ast, env)
      {:ok, value}
    catch
      :throw, {__MODULE__, failure} -> {:error, failure}
      :error, reason -> {:error, raised(Exception.normalize(:error, reason, __STACKTRACE__))}
    end
  end

  defp ended({:ok, answer}, _limits), do: worded(answer)

  defp ended(nil, limits),
    do:
      {:error,
       %{
         reason: :time,
         limit: :time,
         message:
           plain("default", gettext_noop("It ran past its limit of {$ms} ms and was stopped."),
             ms: limits.time_ms
           )
       }}

  defp ended({:exit, :killed}, limits),
    do:
      {:error,
       %{
         reason: :memory,
         limit: :memory,
         message:
           plain(
             "default",
             gettext_noop("It used more than its {$mb} MB of memory and was stopped."),
             mb: limits.memory_mb
           )
       }}

  defp ended({:exit, reason}, _limits),
    do:
      {:error,
       %{
         reason: :script,
         limit: nil,
         message: plain("default", gettext_noop("It stopped: {$reason}"), reason: inspect(reason))
       }}

  # ---- the walk ----

  defp eval(ast, env) do
    step!()
    value(ast, env)
  end

  defp value({:__block__, _meta, exprs}, env),
    do: Enum.reduce(exprs, {nil, env}, fn expr, {_last, env} -> eval(expr, env) end)

  defp value(literal, env)
       when is_number(literal) or is_binary(literal) or is_boolean(literal) or is_nil(literal),
       do: {literal, env}

  defp value({@name, name}, env) when is_binary(name), do: {atom(name), env}
  defp value(list, env) when is_list(list), do: {list(list, env), env}

  defp value({:{}, _meta, elems}, env),
    do: {elems |> Enum.map(&just(&1, env)) |> List.to_tuple(), env}

  defp value({:%{}, _meta, [{:|, _bar, [map, pairs]}]}, env) do
    case just(map, env) do
      %{} = held when not is_struct(held) ->
        {Map.merge(held, pairs(pairs, env)), env}

      _other ->
        fail!(:script, gettext_noop("Only a map can be changed with %\\{map | key => value\\}."))
    end
  end

  defp value({:%{}, _meta, pairs}, env), do: {pairs(pairs, env), env}
  defp value({:<<>>, _meta, parts}, env), do: {text(parts, env), env}

  defp value({:&, _meta, [index]}, env) when is_integer(index),
    do: {Map.fetch!(env, {:&, index}), env}

  defp value({{@name, name}, _meta, context}, env) when is_atom(context) do
    case Map.fetch(env, name) do
      {:ok, held} ->
        {held, env}

      :error ->
        fail!(
          :script,
          {gettext_noop("It reads {$name}, which it does not have."), name: name}
        )
    end
  end

  defp value({:=, _meta, [pattern, expr]}, env) do
    {held, env} = eval(expr, env)

    case match(pattern, held, env) do
      {:ok, env} -> {held, env}
      :error -> fail!(:script, gettext_noop("Its = does not match the value on its right."))
    end
  end

  defp value({:|>, _meta, [_left, _right]} = pipe, env), do: eval(piped(pipe), env)

  defp value({op, _meta, [left, right]}, env) when op in [:and, :&&, :or, :||],
    do: {logic(op, just(left, env), right, env), env}

  defp value({op, _meta, [operand]}, env) when op in [:not, :!] do
    case {op, just(operand, env)} do
      {:not, held} when is_boolean(held) -> {not held, env}
      {:not, _held} -> fail!(:script, gettext_noop("not needs true or false."))
      {:!, held} -> {!held, env}
    end
  end

  defp value({op, _meta, [operand]}, env) when op in [:-, :+],
    do: {apply(Kernel, op, [just(operand, env)]), env}

  defp value({:<>, _meta, [left, right]}, env),
    do: {sized(just(left, env) <> just(right, env)), env}

  defp value({:in, _meta, [left, right]}, env),
    do: {Enum.member?(just(right, env), just(left, env)), env}

  defp value({:.., _meta, [first, last]}, env),
    do: {Range.new(just(first, env), just(last, env)), env}

  defp value({:..//, _meta, [first, last, step]}, env),
    do: {Range.new(just(first, env), just(last, env), just(step, env)), env}

  defp value({op, _meta, [left, right]}, env) when op in @binary,
    do: {apply(Kernel, op, [just(left, env), just(right, env)]), env}

  defp value({:fn, _meta, clauses}, env), do: {closure(clauses, env), env}
  defp value({:&, _meta, [body]}, env), do: {capture(body, env), env}

  defp value({{:., _dot, [Access, :get]}, _meta, [data, key]}, env),
    do: {access(just(data, env), just(key, env)), env}

  defp value({{:., _dot, [{:__aliases__, _alias, parts}, {@name, fun}]}, _meta, args}, env)
       when is_list(args) do
    {module, fun} = remote!(alias_name(parts), fun, length(args))
    {apply(module, fun, Enum.map(args, &just(&1, env))), env}
  end

  defp value({{:., _dot, [target, {@name, key}]}, _meta, []}, env),
    do: {field(just(target, env), key), env}

  defp value({{:., _dot, [fun]}, _meta, args}, env) when is_list(args) do
    case just(fun, env) do
      held when is_function(held, length(args)) ->
        {apply(held, Enum.map(args, &just(&1, env))), env}

      _other ->
        fail!(
          :script,
          gettext_noop("It calls something that is not a function of that many arguments.")
        )
    end
  end

  defp value({{@name, name}, _meta, args}, env) when name in @specials and is_list(args),
    do: special(name, args, env)

  defp value({{@name, name}, _meta, args}, env) when is_list(args) do
    case Allowed.local(name, length(args)) do
      {:ok, {module, fun}} -> {apply(module, fun, Enum.map(args, &just(&1, env))), env}
      :error -> throw({__MODULE__, refused("#{name}/#{length(args)}")})
    end
  end

  defp value({left, right}, env), do: {{just(left, env), just(right, env)}, env}

  defp value(_other, _env),
    do: fail!(:refused, gettext_noop("It uses a part of Elixir an expression may not use."))

  defp just(ast, env), do: ast |> eval(env) |> elem(0)

  # `left |> call(args)` is `call(left, args)`, read before it runs and when it runs alike.
  defp piped({:|>, _meta, [left, {callee, meta, args}]}) when is_list(args),
    do: {callee, meta, [left | args]}

  defp piped({:|>, _meta, [left, {callee, meta, context}]}) when is_atom(context),
    do: {callee, meta, [left]}

  defp piped(_pipe), do: fail!(:refused, gettext_noop("A |> must be followed by a call."))

  defp list(list, env) do
    case List.last(list) do
      {:|, _meta, [head, tail]} ->
        Enum.map(Enum.drop(list, -1), &just(&1, env)) ++ [just(head, env) | just(tail, env)]

      _proper ->
        Enum.map(list, &just(&1, env))
    end
  end

  defp pairs(pairs, env),
    do: Map.new(pairs, fn {key, held} -> {key(key, env), just(held, env)} end)

  # A map's key written as an atom (`total:` or `:total`) is its text, as the run's data keeps it.
  defp key({@name, name}, _env) when is_binary(name), do: name
  defp key(key, env), do: just(key, env)

  defp text(parts, env) do
    parts
    |> Enum.map(fn
      part when is_binary(part) ->
        part

      {:"::", _meta, [{{:., _dot, [Kernel, :to_string]}, _call, [expr]}, _binary]} ->
        to_string(just(expr, env))

      _other ->
        fail!(:refused, gettext_noop("Text may only hold its own words and interpolated values."))
    end)
    |> IO.iodata_to_binary()
    |> sized()
  end

  defp sized(text) when byte_size(text) > @string_bytes,
    do:
      fail!(
        :memory,
        {gettext_noop("It made a text longer than {$count} bytes."), count: @string_bytes},
        :memory
      )

  defp sized(text), do: text

  defp logic(:and, held, right, env) when is_boolean(held), do: held and logic_right(right, env)

  defp logic(:and, _held, _right, _env),
    do: fail!(:script, gettext_noop("and needs true or false on its left."))

  defp logic(:or, held, right, env) when is_boolean(held), do: held or logic_right(right, env)

  defp logic(:or, _held, _right, _env),
    do: fail!(:script, gettext_noop("or needs true or false on its left."))

  defp logic(:&&, held, right, env), do: held && just(right, env)
  defp logic(:||, held, right, env), do: held || just(right, env)

  defp logic_right(right, env), do: just(right, env)

  defp access(%{} = data, key) when is_binary(key), do: Map.get(data, key)
  defp access(%{} = data, key), do: Map.get(data, key)
  defp access(data, key) when is_list(data) and is_atom(key), do: Keyword.get(data, key)
  defp access(nil, _key), do: nil
  defp access(_data, _key), do: fail!(:script, gettext_noop("[] reads a key of a map only."))

  # `map.key` reads the key as text, the run's data keeping its keys so; a struct (a date) keeps
  # its keys as atoms, read only when the VM has that atom.
  defp field(%{} = data, key) when is_struct(data), do: Map.get(data, atom(key))
  defp field(%{} = data, key), do: Map.get(data, key)
  defp field(nil, _key), do: nil

  defp field(_data, key),
    do:
      fail!(
        :script,
        {gettext_noop("It reads .{$key} of something that is not a map."), key: key}
      )

  defp alias_name(parts),
    do:
      Enum.map_join(parts, ".", fn
        {@name, part} -> part
        _other -> fail!(:refused, gettext_noop("It names a module an expression may not use."))
      end)

  defp remote!(module, fun, arity) do
    case Allowed.remote(module, fun, arity) do
      {:ok, found} -> found
      :error -> throw({__MODULE__, refused("#{module}.#{fun}/#{arity}")})
    end
  end

  # ---- if, unless, case, cond ----

  defp special(name, [condition, branches], env) when name in ["if", "unless"] do
    held = just(condition, env)
    truthy = if name == "if", do: held, else: !held

    case truthy do
      falsy when falsy in [false, nil] -> {run_branch(branches, "else", env), env}
      _true -> {run_branch(branches, "do", env), env}
    end
  end

  defp special("case", [subject, [{do_key, clauses}]], env) when do_key in [:do, {@name, "do"}],
    do: {clauses(clauses, [just(subject, env)], env, "case"), env}

  defp special("cond", [[{do_key, clauses}]], env) when do_key in [:do, {@name, "do"}] do
    found =
      Enum.find_value(clauses, :none, fn {:->, _meta, [[condition], body]} ->
        case just(condition, env) do
          falsy when falsy in [false, nil] -> nil
          _true -> {:ok, just(body, env)}
        end
      end)

    case found do
      {:ok, held} -> {held, env}
      :none -> fail!(:script, gettext_noop("No cond clause was true."))
    end
  end

  defp special(name, _args, _env), do: throw({__MODULE__, refused(name)})

  defp run_branch(branches, which, env) do
    case Enum.find(branches, &branch?(&1, which)) do
      {_key, body} -> just(body, env)
      nil -> nil
    end
  end

  defp branch?({{@name, which}, _body}, which), do: true
  defp branch?({key, _body}, which) when is_atom(key), do: Atom.to_string(key) == which
  defp branch?(_other, _which), do: false

  # ---- fn and & ----

  defp closure(clauses, env) do
    arity = clauses |> hd() |> clause_params() |> length()
    function(arity, fn args -> called(fn -> clauses(clauses, args, env, "fn") end) end)
  end

  defp clause_params({:->, _meta, [[{:when, _when, params_and_guard}], _body]}),
    do: Enum.drop(params_and_guard, -1)

  defp clause_params({:->, _meta, [params, _body]}), do: params

  defp clauses(clauses, args, env, place) do
    found =
      Enum.find_value(clauses, :none, fn clause ->
        {params, guard, body} = clause_parts(clause)

        with {:ok, env} <- match_all(params, args, env),
             true <- guard == nil or just(guard, env) == true do
          {:ok, just(body, env)}
        else
          _no -> nil
        end
      end)

    case found do
      {:ok, held} ->
        held

      :none ->
        fail!(
          :script,
          {gettext_noop("No {$place} clause matches."), place: place}
        )
    end
  end

  defp clause_parts({:->, _meta, [[{:when, _when, params_and_guard}], body]}),
    do: {Enum.drop(params_and_guard, -1), List.last(params_and_guard), body}

  defp clause_parts({:->, _meta, [params, body]}), do: {params, nil, body}

  defp capture(
         {:/, _meta,
          [{{:., _dot, [{:__aliases__, _alias, parts}, {@name, fun}]}, _call, []}, arity]},
         _env
       )
       when is_integer(arity) do
    {module, fun} = remote!(alias_name(parts), fun, arity)
    applied(module, fun, arity)
  end

  defp capture({:/, _meta, [{{@name, fun}, _call, context}, arity]}, _env)
       when is_atom(context) and is_integer(arity) do
    case Allowed.local(fun, arity) do
      {:ok, {module, fun}} ->
        applied(module, fun, arity)

      :error ->
        throw({__MODULE__, refused("#{fun}/#{arity}")})
    end
  end

  defp capture(body, env) do
    arity = captured(body)

    function(arity, fn args -> called(fn -> just(body, Map.merge(env, bound(args))) end) end)
  end

  defp applied(module, fun, arity),
    do: function(arity, fn args -> called(fn -> apply(module, fun, args) end) end)

  defp bound(args),
    do: args |> Enum.with_index(1) |> Map.new(fn {held, index} -> {{:&, index}, held} end)

  defp captured(body) do
    {_ast, highest} =
      Macro.prewalk(body, 0, fn
        {:&, _meta, [index]} = node, highest when is_integer(index) -> {node, max(index, highest)}
        node, highest -> {node, highest}
      end)

    highest
  end

  defp function(0, run), do: fn -> run.([]) end
  defp function(1, run), do: fn a -> run.([a]) end
  defp function(2, run), do: fn a, b -> run.([a, b]) end
  defp function(3, run), do: fn a, b, c -> run.([a, b, c]) end
  defp function(4, run), do: fn a, b, c, d -> run.([a, b, c, d]) end

  defp function(_arity, _run),
    do: fail!(:refused, gettext_noop("A function it makes takes at most 4 arguments."))

  # A call of a function the code made is one step and one level deeper.
  defp called(run) do
    step!()
    depth = Process.get(@depth_key) + 1
    limits = Process.get(@limits_key)

    if depth > limits.depth,
      do:
        fail!(
          :depth,
          {gettext_noop("It nested more than {$count} calls and was stopped."),
           count: limits.depth},
          :depth
        )

    Process.put(@depth_key, depth)
    held = run.()
    Process.put(@depth_key, depth - 1)
    held
  end

  # ---- patterns ----

  defp match_all(params, args, env) when length(params) == length(args) do
    params
    |> Enum.zip(args)
    |> Enum.reduce_while({:ok, env}, fn {param, arg}, {:ok, env} ->
      case match(param, arg, env) do
        {:ok, env} -> {:cont, {:ok, env}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp match_all(_params, _args, _env), do: :error

  defp match({{@name, "_" <> _rest}, _meta, context}, _held, env) when is_atom(context),
    do: {:ok, env}

  defp match({{@name, name}, _meta, context}, held, env) when is_atom(context),
    do: {:ok, Map.put(env, name, held)}

  defp match({:^, _meta, [{{@name, name}, _var, _context}]}, held, env),
    do: same(Map.get(env, name), held, env)

  defp match({@name, name}, held, env), do: same(atom(name), held, env)

  defp match(literal, held, env)
       when is_number(literal) or is_binary(literal) or is_boolean(literal) or is_nil(literal),
       do: same(literal, held, env)

  defp match(list, held, env) when is_list(list) and is_list(held),
    do: match_list(list, held, env)

  defp match({:{}, _meta, elems}, held, env) when is_tuple(held),
    do: match_all(elems, Tuple.to_list(held), env)

  defp match({:%{}, _meta, pairs}, %{} = held, env), do: match_map(pairs, held, env)

  defp match({:=, _meta, [left, right]}, held, env) do
    with {:ok, env} <- match(left, held, env), do: match(right, held, env)
  end

  defp match({:<>, _meta, [prefix, rest]}, held, env)
       when is_binary(prefix) and is_binary(held) do
    case String.starts_with?(held, prefix) do
      true ->
        match(
          rest,
          binary_part(held, byte_size(prefix), byte_size(held) - byte_size(prefix)),
          env
        )

      false ->
        :error
    end
  end

  defp match({left, right}, {held_left, held_right}, env) when not is_atom(left),
    do: match_all([left, right], [held_left, held_right], env)

  defp match(pattern, _held, _env) when is_list(pattern) or is_tuple(pattern),
    do: refused_pattern(pattern)

  defp match(_pattern, _held, _env), do: :error

  defp refused_pattern({form, _meta, _parts}) when form in [:{}, :%{}, :<>, :^], do: :error
  defp refused_pattern(list) when is_list(list), do: :error
  defp refused_pattern({left, _right}) when not is_atom(left), do: :error

  defp refused_pattern(_other),
    do: fail!(:refused, gettext_noop("It uses a pattern an expression may not use."))

  # Matched as a pattern matches: exactly, so 1 is not 1.0.
  defp same(held, held, env), do: {:ok, env}
  defp same(_pattern, _held, _env), do: :error

  defp match_list([], [], env), do: {:ok, env}

  defp match_list([{:|, _meta, [head, tail]}], [held | rest], env) do
    with {:ok, env} <- match(head, held, env), do: match(tail, rest, env)
  end

  defp match_list([pattern | patterns], [held | rest], env) do
    with {:ok, env} <- match(pattern, held, env), do: match_list(patterns, rest, env)
  end

  defp match_list(_patterns, _held, _env), do: :error

  defp match_map(pairs, held, env) do
    Enum.reduce_while(pairs, {:ok, env}, fn {key, pattern}, {:ok, env} ->
      with {:ok, found} <- map_key(held, key, env),
           {:ok, env} <- match(pattern, found, env) do
        {:cont, {:ok, env}}
      else
        _no -> {:halt, :error}
      end
    end)
  end

  defp map_key(held, {@name, name}, _env) do
    case Map.fetch(held, name) do
      {:ok, found} -> {:ok, found}
      :error -> Map.fetch(held, atom(name))
    end
  end

  defp map_key(held, key, env), do: Map.fetch(held, just(key, env))

  # ---- limits and failures ----

  defp step! do
    steps = Process.get(@steps_key, 0) + 1
    limits = Process.get(@limits_key, @defaults)

    if steps > limits.steps,
      do:
        fail!(
          :steps,
          {gettext_noop("It took more than {$count} steps and was stopped."),
           count: limits.steps},
          :steps
        )

    Process.put(@steps_key, steps)
  end

  @spec fail!(atom(), String.t() | {String.t(), keyword()}) :: no_return()
  @spec fail!(atom(), String.t() | {String.t(), keyword()}, term()) :: no_return()
  defp fail!(reason, message, limit \\ nil),
    do: throw({__MODULE__, %{reason: reason, limit: limit, message: message}})

  # The walk throws a sentence as its message id and bindings; the caller words it once the walk
  # has ended, in its own language and outside the walk's time and memory.
  defp worded({:error, %{message: {msgid, bindings}} = failure}),
    do: {:error, %{failure | message: plain("default", msgid, bindings)}}

  defp worded({:error, %{message: msgid} = failure}) when is_binary(msgid),
    do: {:error, %{failure | message: plain("default", msgid, [])}}

  defp worded(answer), do: answer

  defp refused(call),
    do: %{
      reason: :refused,
      limit: nil,
      message:
        plain(
          "default",
          gettext_noop("It calls {$call}, which an Elixir expression may not call."),
          call: call
        )
    }

  defp raised(exception) do
    message = exception |> Exception.message() |> String.slice(0, 200)

    %{
      reason: :script,
      limit: nil,
      message: {gettext_noop("It could not run: {$message}"), message: message}
    }
  end

  defp not_plain,
    do: %{
      reason: :script,
      limit: nil,
      message:
        gettext(
          "It answered something that is not plain data: a map, a list, a number, text, true, false or nil."
        )
    }

  # An atom the code writes is the VM's atom when there is one and it names no module, else its
  # text: no atom is made, and no module can be handed where a function takes one.
  defp atom(name) do
    found = String.to_existing_atom(name)
    if :erlang.module_loaded(found), do: name, else: found
  rescue
    ArgumentError -> name
  end

  @doc "Whether `value` is plain data: a map with text keys, a list, a number, text, a boolean or nil."
  @spec plain?(term()) :: boolean()
  def plain?(value)
      when is_number(value) or is_binary(value) or is_boolean(value) or is_nil(value),
      do: true

  def plain?(value) when is_list(value), do: Enum.all?(value, &plain?/1)

  def plain?(%{} = value) when not is_struct(value),
    do: Enum.all?(value, fn {key, held} -> is_binary(key) and plain?(held) end)

  def plain?(_value), do: false

  # ---- what it calls, before it runs ----

  @doc """
  The calls in `ast` (`parse/1`) it may not make, each with its line, in the order written:
  `%{call: "System.cmd/2", line: 1, kind: :sandbox}`. A call of a module, an Erlang module or a
  local function outside `MishkaAutomation.ElixirScript.Allowed`, and `defmodule`, `import`,
  `alias`, `require` and the like.
  """
  @spec refused_calls(Macro.t()) :: [
          %{call: String.t(), line: pos_integer() | nil, kind: :sandbox}
        ]
  def refused_calls(ast) do
    {_ast, found} = Macro.prewalk(ast, [], &refused_node/2)
    found |> Enum.reverse() |> Enum.uniq_by(& &1.call)
  end

  defp refused_node(
         {{:., _dot, [{:__aliases__, _alias, parts}, {@name, fun}]}, meta, args} = node,
         found
       )
       when is_list(args),
       do: {node, remote_refused(names(parts), fun, length(args), meta, found)}

  defp refused_node({{:., _dot, [{@name, module}, {@name, fun}]}, meta, args} = node, found)
       when is_list(args),
       do: {node, [call(":#{module}.#{fun}/#{length(args)}", meta) | found]}

  defp refused_node(
         {:&, _meta,
          [
            {:/, _slash,
             [{{:., _dot, [{:__aliases__, _alias, parts}, {@name, fun}]}, meta, []}, arity]}
          ]},
         found
       )
       when is_integer(arity),
       do: {:captured, remote_refused(names(parts), fun, arity, meta, found)}

  defp refused_node(
         {:&, _meta, [{:/, _slash, [{{@name, fun}, meta, context}, arity]}]},
         found
       )
       when is_atom(context) and is_integer(arity),
       do: {:captured, local_refused(fun, arity, meta, found)}

  defp refused_node({{@name, name}, meta, args} = node, found)
       when is_list(args) and name not in @specials,
       do: {node, local_refused(name, length(args), meta, found)}

  defp refused_node({:|>, _meta, [_left, {_callee, _call, args}]} = pipe, found)
       when is_list(args) or is_atom(args),
       do: {piped(pipe), found}

  defp refused_node(node, found), do: {node, found}

  defp names(parts),
    do:
      Enum.map_join(parts, ".", fn
        {@name, part} -> part
        other -> inspect(other)
      end)

  defp remote_refused(module, fun, arity, meta, found) do
    case Allowed.remote(module, fun, arity) do
      {:ok, _found} -> found
      :error -> [call("#{module}.#{fun}/#{arity}", meta) | found]
    end
  end

  defp local_refused(name, arity, meta, found) do
    case Allowed.local(name, arity) do
      {:ok, _found} -> found
      :error -> [call("#{name}/#{arity}", meta) | found]
    end
  end

  defp call(call, meta), do: %{call: call, line: Keyword.get(meta, :line), kind: :sandbox}

  @doc """
  The names `ast` reads that it does not bind itself (with `=`, a `fn`'s or a clause's pattern)
  nor `known` holds, each once, in the order written. A guess for a warning: a name bound in one
  branch counts as bound everywhere.
  """
  @spec unknown_names(Macro.t(), [String.t()]) :: [%{name: String.t(), line: pos_integer() | nil}]
  def unknown_names(ast, known) do
    {_ast, {read, bound}} = Macro.prewalk(ast, {[], MapSet.new(known)}, &named/2)

    read
    |> Enum.reverse()
    |> Enum.reject(&MapSet.member?(bound, &1.name))
    |> Enum.uniq_by(& &1.name)
  end

  defp named({:=, _meta, [pattern, _expr]} = node, {read, bound}),
    do: {node, {read, MapSet.union(bound, bound_names(pattern))}}

  defp named({:->, _meta, [params, _body]} = node, {read, bound}),
    do: {node, {read, MapSet.union(bound, bound_names(params))}}

  defp named({{@name, "_" <> _rest}, _meta, context} = node, acc) when is_atom(context),
    do: {node, acc}

  defp named({{@name, name}, meta, context} = node, {read, bound}) when is_atom(context),
    do: {node, {[%{name: name, line: Keyword.get(meta, :line)} | read], bound}}

  defp named(node, acc), do: {node, acc}

  defp bound_names(pattern) do
    {_ast, names} =
      Macro.prewalk(pattern, MapSet.new(), fn
        {:^, _meta, _pinned}, names ->
          {nil, names}

        {{@name, name}, _meta, context} = node, names when is_atom(context) ->
          {node, MapSet.put(names, name)}

        node, names ->
          {node, names}
      end)

    names
  end
end
