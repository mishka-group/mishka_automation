# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.HubDoor do
  @moduledoc """
  The work of `MishkaAutomation.HubDoor`'s actions: each reads the caller from the action's
  context (`:hub_caller`) and asks `MishkaAutomation.Hub.Catalog` or `MishkaAutomation.Hub.Call`.
  Each one counts against the caller's calls a minute (`MishkaAutomation.Hub.Call.room/2`), so a
  client in a tight loop of `find_tools` is told to wait as one of `call_tool` is.
  Every answer is a map with a `"status"`: `ok`, `asked`, `done`, `refused` or `failed`. A call
  whose input the tool does not take (`{:refused, {:invalid, sentence}}` of
  `MishkaAutomation.Hub.Call.run/4`) is the action's error instead,
  `MishkaAutomation.Hub.Strict.Refused`, which Ash AI answers as a tool error (`isError: true`)
  whose text is the sentence, as it answers a fixed tool's own input it refused.

  A refusal of a tool that is not open to the caller here (`"reason": "not_found"`) says where its
  tools are, by how its group lists them (`MishkaAutomation.Hub.Group`'s `mode`): in `:search`
  mode find them with `find_tools`; in `:full` mode, which lists no `find_tools`, they are the
  ones `tools/list` names, read with `describe_tool`. A full group's list over its budget
  (`MishkaAutomation.Hub.Protocol.Full.budget/0`) names only the fixed tools, and `find_tools`
  says so in a `"message"` beside the tools it found.

  A call that sends `site` from a site user is refused with `"reason": "site"` and a sentence
  (ADR 0027).
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, DoorInput, Group, Open, Tool}
  alias MishkaAutomation.Hub.Lua, as: CodeMode
  alias MishkaAutomation.Hub.Lua.Docs
  alias MishkaAutomation.Hub.Protocol.Full
  alias MishkaAutomation.Hub.Strict.Refused

  @counted %{
    find: "find_tools",
    describe: "describe_tool",
    status: "decision_status",
    lua_docs: "lua_docs"
  }

  @impl true
  def run(input, opts, context) do
    case caller(context) do
      %Caller{} = caller ->
        opts[:op] |> counted(caller, input.arguments) |> hinted(caller) |> done()

      nil ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  defp done(%Refused{} = refused), do: {:error, refused}
  defp done(answer), do: {:ok, answer}

  # Every fixed tool counts against the caller's calls a minute, so a loop of finds or looks
  # waits like a loop of calls: `call_tool` and `lua_eval` count in the door itself.
  defp counted(op, caller, arguments) do
    case Map.fetch(@counted, op) do
      {:ok, name} ->
        case Call.room(caller, name) do
          :ok -> answer(op, caller, arguments)
          {:refused, reason} -> refused(reason)
        end

      :error ->
        answer(op, caller, arguments)
    end
  end

  defp caller(%{source_context: %{hub_caller: %Caller{} = caller}}), do: caller
  defp caller(_context), do: nil

  defp answer(:find, caller, arguments), do: found(listing(caller), caller, arguments[:text])

  defp answer(:describe, caller, %{name: name}) do
    case Catalog.describe(caller, caller.group, name) do
      {:ok, tool} ->
        Map.merge(%{"status" => "ok"}, described(caller, tool))

      {:error, :not_found} ->
        refused(:not_found)
    end
  end

  defp answer(:call, caller, %{name: name} = arguments),
    do: caller |> Call.run(name, arguments[:arguments] || %{}) |> said()

  defp answer(:status, caller, %{call: call_id}), do: caller |> Call.status(call_id) |> said()

  defp answer(:lua_docs, caller, arguments) do
    asked =
      for {key, value} <- arguments,
          key in [:name, :search],
          value != nil,
          into: %{},
          do: {key, value}

    case DoorInput.check(:lua_docs, asked) do
      :ok -> caller |> Docs.answer(asked[:name], asked[:search]) |> documented()
      {:error, _kind, sentence} -> Refused.exception(sentence: sentence)
    end
  end

  defp answer(:lua_eval, caller, %{script: script}), do: caller |> CodeMode.eval(script) |> ran()

  defp documented({:refused, :not_found}),
    do: %{
      "status" => "refused",
      "reason" => "not_found",
      "message" =>
        gettext(
          "No tool, namespace or topic of this name is open to you here. Call lua_docs with no argument for the index, or with search."
        )
    }

  defp documented(answer), do: answer

  defp listed(tool),
    do: %{"name" => tool.name, "summary" => tool.summary, "risk" => to_string(tool.risk)}

  defp described(tool), do: tool |> listed() |> Map.put("arguments", Tool.schema(tool))

  # Nobody is shown only what an open call takes (`MishkaAutomation.Hub.Open.schema/1`).
  defp described(%Caller{open: true}, tool),
    do: tool |> listed() |> Map.put("arguments", Open.schema(tool))

  defp described(_caller, tool), do: described(tool)

  # A full group whose list is over its budget names only the fixed tools in tools/list
  # (`MishkaAutomation.Hub.Protocol.Full`): find_tools says so, from the one list it reads.
  defp found(:full, caller, text) do
    tools = Catalog.for(caller, caller.group)
    answer = shown(Catalog.find(caller, caller.group, text, tools))

    if tools == [] or Full.fits?(tools),
      do: answer,
      else: Map.put(answer, "message", over_budget(length(tools)))
  end

  defp found(_search, caller, text), do: shown(Catalog.find(caller, caller.group, text))

  defp shown(tools), do: %{"status" => "ok", "tools" => Enum.map(tools, &listed/1)}

  defp over_budget(count),
    do:
      gettext(
        "You may use {$count} tools here, more than tools/list can name in a small window, so it names only these fixed tools. Find yours with find_tools, read one with describe_tool and run it with call_tool.",
        count: count
      )

  defp ran({:ok, %{result: result, log: log, calls: calls}}),
    do: %{"status" => "ok", "result" => result, "log" => log, "calls" => calls}

  defp ran({:asked, %{call: call, card: card, tool: tool, calls: calls}}),
    do: %{
      "status" => "asked",
      "call" => call,
      "card" => card,
      "calls" => calls,
      "message" =>
        plain(
          "default",
          gettext_noop(
            "The script stopped at {$tool}: a person decides first. The calls before it ran; ask decision_status with this call once they answer."
          ),
          tool: tool
        )
    }

  defp ran({:failed, %{reason: reason, message: message, calls: calls}}),
    do: %{
      "status" => "failed",
      "reason" => to_string(reason),
      "message" => message,
      "calls" => calls
    }

  defp ran({:refused, :off}),
    do: %{
      "status" => "refused",
      "reason" => "off",
      "message" => gettext("Lua scripts are turned off on this site.")
    }

  defp ran({:refused, reason}), do: refused(reason)

  defp said({:ok, result}), do: %{"status" => "ok", "result" => result}

  defp said({:asked, %{call: call, card: card}}),
    do: %{
      "status" => "asked",
      "call" => call,
      "card" => card,
      "message" =>
        gettext("A person decides first. Ask decision_status with this call once they answer.")
    }

  defp said({:done, outcome}), do: %{"status" => "done", "outcome" => to_string(outcome)}
  defp said({:failed, message}), do: %{"status" => "failed", "message" => message}
  defp said({:refused, {:invalid, sentence}}), do: Refused.exception(sentence: sentence)
  defp said({:refused, reason}), do: refused(reason)

  defp refused({:slow_down, ms}),
    do: %{
      "status" => "refused",
      "reason" => "slow_down",
      "wait_ms" => ms,
      "message" => gettext("Too many calls this minute. Wait and try again.")
    }

  defp refused({:check, sentence}),
    do: %{"status" => "refused", "reason" => "check", "message" => sentence}

  defp refused({:person, sentence}),
    do: %{"status" => "refused", "reason" => "person", "message" => sentence}

  defp refused(:not_found), do: %{"status" => "refused", "reason" => "not_found"}

  defp refused(:site),
    do: %{
      "status" => "refused",
      "reason" => "site",
      "message" => gettext("Only a master names a site. Leave site out: you act on this site.")
    }

  defp refused(:call_not_found),
    do: %{
      "status" => "refused",
      "reason" => "call_not_found",
      "message" =>
        gettext("No call of this id is yours here. Use the call id call_tool answered.")
    }

  defp refused(reason), do: %{"status" => "refused", "reason" => to_string(reason)}

  # A tool not found here: where the caller's tools are, by how its group lists them.
  defp hinted(%{"reason" => "not_found"} = answer, caller)
       when not is_map_key(answer, "message"),
       do: Map.put(answer, "message", not_found(listing(caller)))

  defp hinted(answer, _caller), do: answer

  defp not_found(:full),
    do:
      gettext(
        "No tool of this name is open to you here. Call one of the tools tools/list names, or use find_tools when it names only the fixed tools; read one with describe_tool."
      )

  defp not_found(_search),
    do: gettext("No tool of this name is open to you here. Use find_tools.")

  # The group the door read for this caller, else read now (one read for a made MCP).
  defp listing(%Caller{tool_group: %Group{mode: mode}}), do: mode

  defp listing(%Caller{site_id: site_id, group: key}) do
    case Catalog.group(site_id, key) do
      %Group{mode: mode} -> mode
      nil -> :search
    end
  end
end
