# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Protocol.AshAi do
  @moduledoc """
  Search mode, served by `AshAi.Mcp.Server.handle_post/4` (ADR 0021): an agent sees only
  `MishkaAutomation.HubDoor`'s six fixed tools, however many tools its group holds. The caller's person is the actor, the site
  the tenant, and the caller itself is in the context (`:hub_caller`) with the hub facts under
  `shared.hub`, so each door action knows whom it serves.
  """

  @behaviour MishkaAutomation.Hub.Protocol

  @tools [:find_tools, :describe_tool, :call_tool, :decision_status, :lua_docs, :lua_eval]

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
      tools: @tools,
      mcp_name: "Mishka #{group.label}",
      instructions:
        "Find a tool with find_tools, read its arguments with describe_tool, run it with call_tool. A tool that asks a person first answers asked; look again with decision_status."
    )
  end
end
