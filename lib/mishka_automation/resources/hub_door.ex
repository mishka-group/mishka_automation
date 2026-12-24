# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubDoor do
  @moduledoc """
  The MCP hub's fixed tools (#174, ADR 0021): a resource with no table whose generic actions are
  what an agent sees at `/mcp/<group>`, listed in the domain's `tools` for Ash AI's MCP server
  (`MishkaAutomation.Hub.Protocol.AshAi`). Search mode: an agent finds a tool, reads its inputs and
  calls it by name, so a group of a hundred tools costs its context eight.

    * `find_tools(text)`: the tools of the caller's group whose name and summary hold the words, or say
      the same in others on a site with an embedding model (`MishkaAutomation.Hub.Catalog.search/4`);
      `found_by` in the answer says which;
    * `describe_tool(name)`: one tool, with the JSON schema of its inputs;
    * `call_tool(name, arguments, key)`: runs it through the door (`MishkaAutomation.Hub.Call.run/4`),
      once under its `key` when it sends one;
    * `decision_status(call)`: how a call that asked a person first stands; approved, it runs now
      (`MishkaAutomation.Hub.Call.status/2`);
    * `decision_add_line(call, line)` and `decision_take_back(call, why)`: what the agent does with
      its own question while it waits (`MishkaAutomation.Hub.AskedCard`);
    * `lua_docs(name or search)` and `lua_eval(script)`: code mode (#184, `MishkaAutomation.Hub.Lua`): one
      Lua script calls several tools in one round trip, each through the door.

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
      description "Finds the tools you may use here by words of their name and summary, and by meaning where the site has a model for it (found_by says which). Answers each tool's name, summary and risk; read one with describe_tool and run it with call_tool."

      argument :text, :string,
        allow_nil?: true,
        description:
          "Words to look for, or what you want to do; empty lists the first tools by name."

      run {Door, op: :find}
    end

    action :describe_tool, :map do
      description "Describes one tool by its name: what it does, its risk, and the JSON schema of the arguments call_tool takes for it."
      argument :name, :string, allow_nil?: false
      run {Door, op: :describe}
    end

    action :call_tool, :map do
      description "Calls one tool by its name with its arguments, as you, on this site. The arguments are the shape describe_tool shows: the tool's own arguments under input beside its options (id, filter, limit), or all of them at the top level. Answers status ok with the result, asked with a call id when a person decides first (ask decision_status later), or refused with the reason."
      argument :name, :string, allow_nil?: false
      argument :arguments, :map, default: %{}

      argument :key, :string,
        allow_nil?: true,
        description:
          "For a tool that changes something: a new name of your own for this very call, such as a UUID. If you do not get the answer, send the same call with the same key: it never runs twice, you are answered what the first one did. A new call needs a new key."

      run {Door, op: :call}
    end

    action :decision_status, :map do
      description "How a call that asked a person first stands, by the call id call_tool answered. Once it is approved, the call runs now and this answers its result; asked again it answers done. A no answers refused with the person's reason, each time you ask: read it before you ask for the same again."
      argument :call, :string, allow_nil?: false
      run {Door, op: :status}
    end

    action :decision_add_line, :map do
      description "Adds a line to your own question while it waits for a person, by the call id call_tool answered: something they should know before they answer. It never changes what runs after a yes. At most five lines."
      argument :call, :string, allow_nil?: false

      argument :line, :string,
        allow_nil?: false,
        description: "One plain sentence or two, up to 500 letters."

      run {Door, op: :add_line}
    end

    action :decision_take_back, :map do
      description "Takes your own question back while it waits for a person, by the call id call_tool answered, when its answer is no longer needed: the card ends with your reason and the call never runs. An answer given first stands; read it with decision_status."
      argument :call, :string, allow_nil?: false

      argument :why, :string,
        allow_nil?: false,
        description: "Why it is no longer needed, up to 500 letters."

      run {Door, op: :take_back}
    end

    action :lua_docs, :map do
      description "Code mode: how to write one Lua script that calls several tools at once. With no argument, an index: the namespaces under cms with their counts, and the topics. With name, one namespace (cms.blog), one tool by its name or namespace with its arguments, or one topic (filters, pagination, fields, errors, sites). With search, the tools that match the words. Lists only the tools a script may call here (those that run without asking a person)."

      argument :name, :string,
        allow_nil?: true,
        description: "A namespace, a tool or a topic to read; empty for the index."

      argument :search, :string,
        allow_nil?: true,
        description: "Words to find tools by; send name or search, not both."

      run {Door, op: :lua_docs}
    end

    action :lua_eval, :map do
      description "Use it when an answer needs several reads or one call per record: one Lua script makes them all in one go, as lua_docs shows. It runs as you, on this site, within the site's time and memory limits. Inside it, cms.<namespace>.<tool>(arguments) or hub.call(name, arguments) calls a tool as call_tool does; a call that did not run answers nil and an error table with a code. Answers status ok with the script's result and every call it made, asked with a call id when a tool asks a person first (the script stops there), or failed with the reason."
      argument :script, :string, allow_nil?: false
      run {Door, op: :lua_eval}
    end
  end
end
