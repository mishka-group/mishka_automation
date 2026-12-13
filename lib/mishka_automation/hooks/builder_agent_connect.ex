# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderAgentConnect do
  @moduledoc """
  Tells the page editor's Assistant tab where an agent connects (#200): on the builder's
  `"builder:agent:connect"` event (`MishkaCmsBuilderWeb.Live.PageAgents`), one entry with the
  address of the site's `content` MCP, whose tools edit the document
  (`builder:document:read`, `:apply`, `:undo`). The address is the site's own
  (`MishkaAutomation.Hub.Page.Facts.origin/1`); a site whose address is not known, or that turned
  the `content` MCP off (ADR 0028), gets no entry. No query: the sites and the groups in memory.
  """
  use MishkaInstaller.Event.Hook, event: "builder:agent:connect", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Catalog, Group}
  alias MishkaAutomation.Hub.Page.Facts

  @group "content"

  @impl true
  def call(%{entries: entries, site_id: site_id} = payload) when is_list(entries),
    do: {:reply, %{payload | entries: entries ++ entries(site_id)}}

  def call(payload), do: {:reply, payload}

  @doc "The entries for the document of `site_id`: its `content` MCP's address, or none."
  @spec entries(String.t() | nil) :: [%{label: String.t(), value: String.t()}]
  def entries(site_id) when is_binary(site_id) do
    with %Group{} = group <- Catalog.group(site_id, @group),
         origin when origin != "" <- Facts.origin(site_id) do
      [%{label: gettext("MCP address"), value: Facts.address(origin, Group.address(group))}]
    else
      _unknown -> []
    end
  end

  def entries(_site_id), do: []
end
