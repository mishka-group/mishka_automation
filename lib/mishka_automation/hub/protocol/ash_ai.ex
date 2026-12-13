# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Protocol.AshAi do
  @moduledoc """
  Search mode, served by `AshAi.Mcp.Server.handle_post/4` (ADR 0021): an agent sees only
  `MishkaAutomation.HubDoor`'s six fixed tools, however many tools its group holds, or four on a
  site that turned Lua off (no `lua_docs` and `lua_eval`, `MishkaAutomation.Script.enabled?/1`). The caller's person is the actor, the site
  the tenant, and the caller itself is in the context (`:hub_caller`) with the hub facts under
  `shared.hub`, so each door action knows whom it serves. Each fixed tool's arguments are checked
  before it runs (`MishkaAutomation.Hub.DoorInput.arranged/3`, Ash AI's
  `tool_argument_transformer`): a key beside `"input"`, a key the tool does not take or a wrong
  value is refused with one sentence. A full group
  (`MishkaAutomation.Hub.Protocol.Full`) is answered here too, with its own instructions.
  """

  @behaviour MishkaAutomation.Hub.Protocol

  alias MishkaAutomation.Hub.DoorInput

  @tools [:find_tools, :describe_tool, :call_tool, :decision_status]
  @code_mode [:lua_docs, :lua_eval]

  @impl true
  def handle(conn, caller, group) do
    context = %{
      hub_caller: caller,
      shared: %{
        hub: %{
          client_id: caller.client_id,
          client_name: caller.client_name,
          group: caller.group,
          read_only: caller.read_only
        }
      }
    }

    session = conn |> Plug.Conn.get_req_header("mcp-session-id") |> List.first()

    conn
    |> Ash.PlugHelpers.set_actor(caller.user)
    |> Ash.PlugHelpers.set_tenant(caller.site_id)
    |> Ash.PlugHelpers.set_context(context)
    |> AshAi.Mcp.Server.handle_post(conn.body_params, session,
      otp_app: :mishka_automation,
      actions: [{MishkaAutomation.HubDoor, :*}],
      tools: tools(caller.site_id),
      mcp_name: "Mishka #{group.label}",
      tool_argument_transformer: &DoorInput.arranged/3,
      instructions: instructions(group)
    )
  end

  # Sent to the agent as it is: no page's isolate marks.
  defp instructions(%{mode: :full}),
    do:
      "Call a tool by its name; a tool that asks a person answers asked, look again with decision_status."

  defp instructions(_search),
    do:
      "Find a tool with find_tools, read its arguments with describe_tool, run it with call_tool. A tool that asks a person first answers asked; look again with decision_status."

  defp tools(site_id) do
    case MishkaAutomation.Script.enabled?(site_id) do
      true -> @tools ++ @code_mode
      false -> @tools
    end
  end
end
