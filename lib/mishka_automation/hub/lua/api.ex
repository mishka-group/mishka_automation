# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Lua.Api do
  @moduledoc """
  What a code-mode script of the MCP hub (`MishkaAutomation.Hub.Lua`) may call: `hub.call` and
  the namespaces under `cms` (ADR 0029).

      local posts = assert(cms.blog.blog_post.read({ limit = 5, fields = { "title", "slug" } }))
      -- the same as hub.call("blog:blog_post:read", { limit = 5, fields = { "title", "slug" } })

      local post, err = cms.blog.blog_post.create({ input = { title = "" } })
      if not post then return err.errors[1].code end

  `hub.call(name, arguments)` passes the door (`MishkaAutomation.Hub.Call.run/3`) as the
  script's caller, so each call is counted, checked and logged as one `call_tool` would be. It
  answers the tool's result as a table, or `nil` and the error table of
  `MishkaAutomation.Hub.Error` (`class`, and `errors` each with its `code`, `fields` and
  `message`), so `assert(...)` raises it and the script may read the code and go on.

  A call that changes something may be named with a third argument, `hub.call(name, arguments,
  key)`: a script sent again makes that call once, as `call_tool`'s `key` does.

  `cms` is the caller's surface (`MishkaAutomation.Hub.Lua.Docs.surface/1`) as plain Lua tables,
  set when the script starts (`install/3`): one table per namespace, and at each tool's path a
  function that is `hub.call` with that tool's name, so it passes the same door. A tool the
  caller may not call has no path (`cms.<its path>` is nil), and a namespace lists its tools with
  `pairs`. Call a tool with a dot and one table of arguments (`cms.x.y.read({})` or
  `cms.x.y.read{}`); a call with a colon or more than one argument raises.

  A tool that asks a person first stops the script there: the door opened the card, the call
  raises, and every call after it raises too, so a `pcall` cannot carry on writing. The script's
  process remembers that it stopped (its own process dictionary; the process ends with the
  script).

  Each call is told to the process that started the script (`{ref, :call, map, result}`), in order,
  so the answer says which ran, and what each answered, even when the script was stopped by a limit.

  Each call runs in a task of `MishkaAutomation.Script.Tasks` that the script waits for but does
  not own (not linked), so a script the sandbox stops in the middle of a call leaves that call to
  end: what its tool changed is kept and its call log row is written, as for `call_tool`. A call
  whose task crashes answers `failed`. The script's own time stands still while a call runs
  (`MishkaAutomation.Script.uncounted/2`): a tool that waits (`tasks.ask` with `wait_seconds`) or
  works for some seconds does not end it, and all its calls together have the bound of
  every host call's waits.

  What a tool answered may be handed on as it is: a list that is empty in the answer is an empty
  list again in the next call's arguments (`MishkaAutomation.Script.Tables`).
  """

  use Lua.API, scope: "hub"
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{AnswerSize, Call, Claims, Error}
  alias MishkaAutomation.Script
  alias MishkaAutomation.Script.Tables

  @stopped {__MODULE__, :stopped}
  @key_letters 200

  deflua call(name), lua do
    called(name, nil, lua, Process.get(@stopped, false))
  end

  deflua call(name, args), lua do
    called(name, args, lua, Process.get(@stopped, false))
  end

  deflua call(name, args, key), lua do
    called(name, args, key, lua, Process.get(@stopped, false))
  end

  @doc """
  Sets `cms` from the namespaces the script's starter handed it (`spaces` in
  `MishkaAutomation.Script.given/1`'s `hub`), each tool a function that calls it through the door.
  """
  @impl Lua.API
  def install(lua, _scope, _data) do
    case Script.given(lua) do
      %{hub: %{spaces: %{} = spaces}} -> Lua.set!(lua, [:cms], callable(spaces))
      _none -> lua
    end
  end

  defp callable(branch),
    do:
      Map.new(branch, fn
        {key, %{} = deeper} -> {key, callable(deeper)}
        {key, name} -> {key, fn args, lua -> path_called(name, args, lua) end}
      end)

  defp path_called(name, [], lua), do: called(name, nil, lua, Process.get(@stopped, false))
  defp path_called(name, [args], lua), do: called(name, args, lua, Process.get(@stopped, false))

  defp path_called(_name, _more, _lua),
    do:
      runtime_exception!(
        gettext(
          "Call a tool with a dot and one table of arguments: cms.blog.blog_post.read(\\{\\})."
        )
      )

  defp called(name, args, lua, stopped?), do: called(name, args, nil, lua, stopped?)

  defp called(_name, _args, _key, _lua, true),
    do: runtime_exception!(gettext("The script stopped: a call before asks a person first."))

  defp called(name, args, key, lua, false) when is_binary(name) do
    %{hub: %{caller: caller, to: to, ref: ref}} = Script.given(lua)
    answer = kept_call(caller, name, arguments(args, lua), key: keyed(caller, key))
    send(to, {ref, :call, told(name, answer), handed(answer)})
    answered(answer, lua)
  end

  defp called(_name, _args, _key, _lua, false),
    do: runtime_exception!(gettext("hub.call needs a tool name."))

  defp keyed(_caller, nil), do: nil

  defp keyed(caller, key) when is_binary(key) and key != "" do
    case String.length(key) <= @key_letters do
      true -> Claims.of_client(caller, key)
      false -> no_key()
    end
  end

  defp keyed(_caller, _key), do: no_key()

  defp no_key,
    do:
      runtime_exception!(
        gettext("hub.call takes its key as a text of at most {$count} letters.",
          count: @key_letters
        )
      )

  defp kept_call(caller, name, arguments, opts) do
    task =
      Task.Supervisor.async_nolink(Script.tasks(), Call, :run, [
        caller,
        name,
        arguments,
        [most: AnswerSize.limits()[:script]] ++ opts
      ])

    case Script.uncounted(fn -> Task.yield(task, :infinity) end, name) do
      {:ok, answer} -> answer
      {:exit, _reason} -> {:failed, gettext("The tool's call stopped before it answered.")}
    end
  end

  defp arguments(nil, _lua), do: %{}

  defp arguments(args, lua) when is_table(args) do
    case Tables.decode(lua, args) do
      %{} = map -> map
      _list -> %{}
    end
  end

  defp arguments(_args, _lua),
    do: runtime_exception!(gettext("hub.call takes its arguments as a table."))

  defp answered({:ok, result}, lua), do: encoded([result], lua)

  defp answered({:asked, _asked}, _lua) do
    Process.put(@stopped, true)
    runtime_exception!(gettext("A person decides first."))
  end

  defp answered(not_run, lua), do: encoded([nil, Error.of(not_run)], lua)

  defp encoded(values, lua), do: Enum.map_reduce(values, lua, &Tables.encode(&2, &1))

  # What the tool answered, for a script a limit stops before it returns anything.
  defp handed({:ok, result}), do: result
  defp handed(_not_run), do: nil

  defp told(name, {:asked, %{call: call, card: card}}),
    do: %{"tool" => name, "status" => "asked", "call" => call, "card" => card}

  defp told(name, {:refused, reason}),
    do: %{"tool" => name, "status" => "refused", "reason" => Error.code(reason)}

  defp told(name, {outcome, _answer}), do: %{"tool" => name, "status" => to_string(outcome)}
end
