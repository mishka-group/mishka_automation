# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderAgentConnect do
  @moduledoc """
  Tells an editor's Assistant tab where an agent connects (#200, #204): on the builder's
  `"builder:agent:connect"` event (`MishkaCmsBuilderWeb.Live.PageAgents`), a picker of the agents
  the hub writes Connect lines for (`MishkaAutomation.Hub.Connect.agents/0`), each with its whole
  setup for the site's MCP whose tools edit that editor's document, signing in through the browser
  (the same blocks the hub's Connect shows, `MishkaAutomation.Hub.Connect.lines/2`), then that
  MCP's address. The builder draws them under one "Connect an agent" row.

  | Editor | MCP | Its tools |
  |---|---|---|
  | the workflow builder (`{:kind, "automation.workflow"}`) | `dev` (`/mcp/dev`) | `workflows.read_graph`, `.apply`, `.undo`, `.check` |
  | a page, a layout, an error page, a component, any other kind | `content` (`/mcp/content`) | `builder:document:read`, `:apply`, `:undo` |

  The address is the site's own (`MishkaAutomation.Hub.Page.Facts.origin/1`); a site whose address
  is not known, or that turned that MCP off (ADR 0028), gets no entry. Cursor's browser sign-in
  follows the site's "Agents may register themselves". No query: the sites, the settings, the
  groups and the agents in memory.
  """
  use MishkaInstaller.Event.Hook, event: "builder:agent:connect", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Catalog, Connect, Group, Settings}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomationWeb.Builder.WorkflowKind

  @impl true
  def call(%{entries: entries, site_id: site_id} = payload) when is_list(entries),
    do: {:reply, %{payload | entries: entries ++ entries(site_id, Map.get(payload, :section))}}

  def call(payload), do: {:reply, payload}

  @doc """
  The entries for a document of `section` on `site_id`: the agents' picker, each agent's setup
  for its MCP, then the address, or none.
  """
  @spec entries(String.t() | nil, term()) :: [map()]
  def entries(site_id, section \\ :page)

  def entries(site_id, section) when is_binary(site_id) do
    with %Group{} = group <- Catalog.group(site_id, group_of(section)),
         origin when origin != "" <- Facts.origin(site_id) do
      path = Group.address(group)
      address = Facts.address(origin, path)

      setup = %{
        address: address,
        name: Connect.client_name(path),
        way: :browser,
        registration?: Settings.registration?(site_id)
      }

      [
        %{label: gettext("Your agent"), choices: choices(setup)},
        %{label: gettext("MCP address"), value: address}
      ]
    else
      _unknown -> []
    end
  end

  def entries(_site_id, _section), do: []

  @doc "The key of the MCP whose tools edit a document of `section`."
  @spec group_of(term()) :: String.t()
  def group_of({:kind, key}) when is_binary(key), do: kind_group(key)
  def group_of(key) when is_binary(key), do: kind_group(key)
  def group_of(_section), do: "content"

  defp kind_group(key) do
    case key == WorkflowKind.key() do
      true -> "dev"
      false -> "content"
    end
  end

  defp choices(setup) do
    for agent <- Connect.agents(),
        blocks = Connect.lines(agent, setup),
        blocks != [],
        do: %{
          key: agent.key,
          label: Gettext.dgettext(MishkaCmsCore.Gettext, "default", agent.label),
          blocks: blocks
        }
  end
end
