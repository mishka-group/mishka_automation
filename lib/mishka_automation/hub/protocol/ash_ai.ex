# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Protocol.AshAi do
  @moduledoc """
  Search mode, served by `AshAi.Mcp.Server.handle_post/4` (ADR 0021): an agent sees only
  `MishkaAutomation.HubDoor`'s eight fixed tools, however many tools its group holds, or six on a
  site that turned Lua off (no `lua_docs` and `lua_eval`, `MishkaAutomation.Script.enabled?/1`).
  The instructions start by naming the site the address acts on and where its pages are
  (`MishkaCmsCore.Helpers.site_url/2`, read from the site state, no query), so an agent needs no
  call to learn either. The caller's person is the actor, the site the tenant, and the caller itself is in the context (`:hub_caller`) with the hub facts under
  `shared.hub`, so each door action knows whom it serves. Each fixed tool's arguments are checked
  before it runs (`MishkaAutomation.Hub.DoorInput.arranged/3`, Ash AI's
  `tool_argument_transformer`): a key beside `"input"`, a key the tool does not take or a wrong
  value is refused with one sentence. Ash AI answers a tool error as text alone, so before the
  answer is sent (`Plug.Conn.register_before_send/2`) each tool error whose text is the door's
  error table (`MishkaAutomation.Hub.Error`) gets that table as its `structuredContent` too, as
  ADR 0030 point 6 says. The id of a session holds the app that began it
  (`MishkaAutomation.Hub.ClientApp.session/1`). A full group
  (`MishkaAutomation.Hub.Protocol.Full`) is answered here too, with its own instructions. On a
  site with Lua on, both instructions end in one sentence that sends an answer of several calls
  to `lua_docs` and `lua_eval`.
  """

  @behaviour MishkaAutomation.Hub.Protocol

  alias MishkaAutomation.Hub.{ClientApp, DoorInput, Strict}
  alias MishkaAutomation.Script
  alias MishkaCmsCore.Runtime.States.SiteState

  @tools [
    :find_tools,
    :describe_tool,
    :call_tool,
    :decision_status,
    :decision_add_line,
    :decision_take_back
  ]
  @code_mode [:lua_docs, :lua_eval]
  @lua_hint "When an answer needs several calls, or one call per record, write one Lua script: read lua_docs, then run it with lua_eval."

  @impl true
  def handle(conn, caller, group) do
    context = %{
      hub_caller: caller,
      shared: %{
        hub: %{
          client_id: caller.client_id,
          client_name: caller.client_name,
          coding_task: caller.coding_task,
          group: caller.group,
          read_only: caller.read_only
        }
      }
    }

    lua? = Script.enabled?(caller.site_id)

    conn
    |> Plug.Conn.register_before_send(&tabled/1)
    |> Ash.PlugHelpers.set_actor(caller.user)
    |> Ash.PlugHelpers.set_tenant(caller.site_id)
    |> Ash.PlugHelpers.set_context(context)
    |> AshAi.Mcp.Server.handle_post(conn.body_params, session(conn, caller),
      otp_app: :mishka_automation,
      actions: [{MishkaAutomation.HubDoor, :*}],
      tools: tools(caller, lua?),
      mcp_name: "Mishka #{group.label}",
      tool_argument_transformer: &DoorInput.arranged/3,
      instructions: site_line(caller.site_id) <> instructions(caller, group, lua?)
    )
  end

  # The id Ash AI gives with the answer to `initialize`; nil has it make one.
  defp session(%{body_params: %{"method" => "initialize"}}, caller), do: ClientApp.session(caller)

  defp session(conn, _caller),
    do: conn |> Plug.Conn.get_req_header("mcp-session-id") |> List.first()

  defp site_line(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name, host: host}} when is_binary(host) ->
        "This address acts on the site #{Strict.name(name)}, whose pages are at #{MishkaCmsCore.Helpers.site_url(host, "/")}. "

      _none ->
        ""
    end
  end

  # Only a body that holds a tool error is read again; any other is sent as Ash AI wrote it.
  defp tabled(%Plug.Conn{resp_body: body} = conn) when is_binary(body) do
    with true <- String.contains?(body, ~s("isError":true)),
         {:ok, answer} <- JSON.decode(body) do
      %{conn | resp_body: answer |> structured() |> JSON.encode!()}
    else
      _no_tool_error -> conn
    end
  end

  defp tabled(conn), do: conn

  defp structured(answers) when is_list(answers), do: Enum.map(answers, &structured/1)

  defp structured(
         %{"result" => %{"isError" => true, "content" => [%{"text" => text} | _]} = result} =
           answer
       )
       when not is_map_key(result, "structuredContent") do
    case JSON.decode(text) do
      {:ok, %{"class" => _class, "errors" => _errors} = table} ->
        %{answer | "result" => Map.put(result, "structuredContent", table)}

      _not_a_table ->
        answer
    end
  end

  defp structured(answer), do: answer

  defp instructions(%{coding_task: id}, _group, _lua?) when is_binary(id),
    do: "Call a tool by its name. They are for the one task you were started for: #{id}."

  defp instructions(_caller, group, lua?), do: instructions(group, lua?)

  # Sent to the agent as it is: no page's isolate marks.
  defp instructions(group, true), do: instructions(group, false) <> " " <> @lua_hint

  defp instructions(%{mode: :full}, false),
    do:
      "Call a tool by its name; a tool that asks a person answers asked, look again with decision_status."

  defp instructions(_search, false),
    do:
      "Find a tool with find_tools, read its arguments with describe_tool, run it with call_tool. A tool that asks a person first answers asked; look again with decision_status."

  @doc """
  The names of the hub's own tools `caller` is listed beside those of its group: finding, calling
  and the decisions, and Lua where the site has it on. No query.
  """
  @spec own_tools(MishkaAutomation.Hub.Caller.t()) :: [atom()]
  def own_tools(caller), do: tools(caller, Script.enabled?(caller.site_id))

  # The agent of a runner calls the tools of its task by their names, which `Full` hands to `call_tool`.
  defp tools(%{coding_task: id}, _lua?) when is_binary(id), do: [:call_tool]
  defp tools(_caller, lua?), do: tools(lua?)

  defp tools(true), do: @tools ++ @code_mode
  defp tools(false), do: @tools
end
