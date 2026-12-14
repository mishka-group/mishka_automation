# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderAgentConnect do
  @moduledoc """
  Tells an editor's Assistant tab where an agent connects (#200, #204): on the builder's
  `"builder:agent:connect"` event (`MishkaCmsBuilderWeb.Live.PageAgents`), the address of the
  site's MCP whose tools edit that editor's document, then, for each agent the hub writes Connect
  lines for (`MishkaAutomation.Hub.Connect.agents/0`), the first line that adds that address to it,
  signing in through the browser.

  | Editor | MCP | Its tools |
  |---|---|---|
  | the workflow builder (`{:kind, "automation.workflow"}`) | `dev` (`/mcp/dev`) | `workflows.read_graph`, `.apply`, `.undo`, `.check` |
  | a page, a layout, an error page, a component, any other kind | `content` (`/mcp/content`) | `builder:document:read`, `:apply`, `:undo` |

  The address is the site's own (`MishkaAutomation.Hub.Page.Facts.origin/1`); a site whose address
  is not known, or that turned that MCP off (ADR 0028), gets no entry. No query: the sites, the
  groups and the agents in memory.
  """
  use MishkaInstaller.Event.Hook, event: "builder:agent:connect", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Catalog, Connect, Group}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomationWeb.Builder.WorkflowKind

  @impl true
  def call(%{entries: entries, site_id: site_id} = payload) when is_list(entries),
    do: {:reply, %{payload | entries: entries ++ entries(site_id, Map.get(payload, :section))}}

  def call(payload), do: {:reply, payload}

  @doc """
  The entries for a document of `section` on `site_id`: its MCP's address and each agent's line
  that adds it, or none.
  """
  @spec entries(String.t() | nil, term()) :: [%{label: String.t(), value: String.t()}]
  def entries(site_id, section \\ :page)

  def entries(site_id, section) when is_binary(site_id) do
    with %Group{} = group <- Catalog.group(site_id, group_of(section)),
         origin when origin != "" <- Facts.origin(site_id) do
      path = Group.address(group)
      address = Facts.address(origin, path)
      [%{label: gettext("MCP address"), value: address} | agent_lines(address, path)]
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

  defp agent_lines(address, path) do
    setup = %{address: address, name: Connect.client_name(path), way: :browser}

    for agent <- Connect.agents(),
        %{text: text} <- agent |> Connect.lines(setup) |> Enum.reject(& &1[:note]) |> Enum.take(1),
        do: %{label: agent.label, value: text}
  end
end
