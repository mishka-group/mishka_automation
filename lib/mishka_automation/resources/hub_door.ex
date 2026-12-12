# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubDoor do
  @moduledoc """
  The MCP hub's fixed tools (#174, ADR 0021): a resource with no table whose generic actions are
  what an agent sees at `/mcp/<group>`, listed in the domain's `tools` for Ash AI's MCP server
  (`MishkaAutomation.Hub.Protocol.AshAi`). Search mode: an agent finds a tool, reads its inputs and
  calls it by name, so a group of a hundred tools costs its context six.

    * `find_tools(text)`: the tools of the caller's group whose name and summary hold the words
      (`MishkaAutomation.Hub.Catalog.find/3`); search by meaning waits for the AI line;
    * `describe_tool(name)`: one tool, with the JSON schema of its inputs;
    * `call_tool(name, arguments)`: runs it through the door (`MishkaAutomation.Hub.Call.run/3`);
    * `decision_status(call)`: how a call that asked a person first stands; approved, it runs now
      (`MishkaAutomation.Hub.Call.status/2`);
    * `lua_docs` and `lua_eval`: code mode, still to come (#184); each answers so.

  Each action only reads the `MishkaAutomation.Hub.Caller` the server put in its context
  (`:hub_caller`) and calls the catalogue or the door; a call without one is refused, so the
  actions do nothing outside the hub.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation

  alias MishkaAutomation.Resources.Actions.HubDoor, as: Door

  actions do
    action :find_tools, :map do
      description "Finds the tools you may use here by words of their name and summary. Answers each tool's name, summary and risk; read one with describe_tool and run it with call_tool."

      argument :text, :string,
        allow_nil?: true,
        description: "Words to look for; empty lists the first tools by name."

      run {Door, op: :find}
    end

    action :describe_tool, :map do
      description "Describes one tool by its name: what it does, its risk, and the JSON schema of the arguments call_tool takes for it."
      argument :name, :string, allow_nil?: false
      run {Door, op: :describe}
    end

    action :call_tool, :map do
      description "Calls one tool by its name with its arguments, as you, on this site. Answers status ok with the result, asked with a call id when a person decides first (ask decision_status later), or refused with the reason."
      argument :name, :string, allow_nil?: false
      argument :arguments, :map, default: %{}
      run {Door, op: :call}
    end

    action :decision_status, :map do
      description "How a call that asked a person first stands, by the call id call_tool answered. Once it is approved, the call runs now and this answers its result."
      argument :call, :string, allow_nil?: false
      run {Door, op: :status}
    end

    action :lua_docs, :map do
      description "Code mode (one Lua script instead of many calls) is not open yet."
      run {Door, op: :lua}
    end

    action :lua_eval, :map do
      description "Code mode (one Lua script instead of many calls) is not open yet."
      argument :script, :string, allow_nil?: true
      run {Door, op: :lua}
    end
  end
end
