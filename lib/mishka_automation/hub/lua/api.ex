# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Lua.Api do
  @moduledoc """
  The one function a code-mode script of the MCP hub has (`MishkaAutomation.Hub.Lua`), under
  `hub`:

      local posts, err = hub.call("blog:blog_post:read", {})
      if err then return nil, err end
      return { drafts = #posts.records }

  `hub.call(name, arguments)` passes the door (`MishkaAutomation.Hub.Call.run/3`) as the script's
  caller, so each call is counted, checked and logged as one `call_tool` would be. It answers
  the tool's result as a table, or `nil` and an error table (`status` `refused` or `failed`,
  `reason`, `message`) the script may read and go on.

  A tool that asks a person first stops the script there: the door opened the card, the call
  raises, and every `hub.call` after it raises too, so a `pcall` cannot carry on writing. The
  script's process remembers that it stopped (its own process dictionary; the process ends with
  the script).

  Each call is told to the process that started the script (`{ref, :call, map}`), in order, so
  the answer says which ran even when the script was stopped by a limit.
  """

  use Lua.API, scope: "hub"
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Call
  alias MishkaAutomation.Script

  @stopped {__MODULE__, :stopped}

  deflua call(name), lua do
    called(name, nil, lua, Process.get(@stopped, false))
  end

  deflua call(name, args), lua do
    called(name, args, lua, Process.get(@stopped, false))
  end

  defp called(_name, _args, _lua, true),
    do: runtime_exception!(gettext("The script stopped: a call before asks a person first."))

  defp called(name, args, lua, false) when is_binary(name) do
    %{hub: %{caller: caller, to: to, ref: ref}} = Script.given(lua)
    answer = Call.run(caller, name, arguments(args, lua))
    send(to, {ref, :call, told(name, answer)})
    answered(answer, lua)
  end

  defp called(_name, _args, _lua, false),
    do: runtime_exception!(gettext("hub.call needs a tool name."))

  defp arguments(nil, _lua), do: %{}

  defp arguments(args, lua) when is_table(args) do
    case lua |> Lua.decode!(args) |> AshLua.Encoder.decode_input() do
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

  defp answered({:refused, {:invalid, sentence}}, lua),
    do:
      encoded([nil, %{"status" => "refused", "reason" => "invalid", "message" => sentence}], lua)

  defp answered({:refused, reason}, lua),
    do: encoded([nil, %{"status" => "refused", "reason" => reason(reason)}], lua)

  defp answered({:failed, message}, lua),
    do: encoded([nil, %{"status" => "failed", "reason" => "failed", "message" => message}], lua)

  defp encoded(values, lua) do
    {refs, lua} = Enum.map_reduce(values, lua, &Lua.encode!(&2, &1))
    {refs, lua}
  end

  defp told(name, {:asked, %{call: call, card: card}}),
    do: %{"tool" => name, "status" => "asked", "call" => call, "card" => card}

  defp told(name, {:refused, reason}),
    do: %{"tool" => name, "status" => "refused", "reason" => reason(reason)}

  defp told(name, {outcome, _answer}), do: %{"tool" => name, "status" => to_string(outcome)}

  defp reason({:slow_down, _ms}), do: "slow_down"
  defp reason({:check, _sentence}), do: "check"
  defp reason({:person, _sentence}), do: "person"
  defp reason({:invalid, _sentence}), do: "invalid"
  defp reason(reason) when is_atom(reason), do: Atom.to_string(reason)
end
