# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.BuilderAgentConnectTest do
  @moduledoc """
  The page editor's Assistant tab names the hub's address (#200): Automation's plugin on the
  builder's `"builder:agent:connect"` adds the site's `content` MCP address, on that site only,
  and nothing for a site whose `content` MCP is off or whose address is not known.
  """
  # The settings memory and the builder's event are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.Settings
  alias MishkaCmsCore.Builder.Events
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Test.Admin

  setup do
    site = create_site!(host: "agents#{System.unique_integer([:positive])}.test", active: true)
    Admin.cache_site(site)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    on_exit(fn -> SettingsState.delete(site.id, Settings.group_off_key("content")) end)
    %{site: site}
  end

  defp entries(site_id, on? \\ true),
    do:
      Events.transform("builder:agent:connect", %{
        section: :page,
        resource_id: Ecto.UUID.generate(),
        site_id: site_id,
        actor: nil,
        on?: on?,
        entries: []
      }).entries

  test "the site's content MCP address is the entry, of that site's host", %{site: site} do
    assert [%{label: label, value: address}] = entries(site.id)
    assert is_binary(label) and label != ""
    assert address =~ site.host
    assert String.ends_with?(address, "/mcp/content")
  end

  test "a site whose content MCP is off, or no site, gets no entry", %{site: site} do
    admin =
      create_user_with_permissions!(["admin:dashboard:automation:hub:manage"], site_id: site.id)

    {:ok, _off} =
      MishkaAutomation.switch_hub_group("content", true, actor: admin, tenant: site.id)

    assert entries(site.id) == []
    assert entries(nil) == []
  end
end
