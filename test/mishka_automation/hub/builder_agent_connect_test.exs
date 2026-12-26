# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.BuilderAgentConnectTest do
  @moduledoc """
  An editor's Assistant tab names the hub's address (#200, #204): Automation's plugin on the
  builder's `"builder:agent:connect"` adds a picker of every agent with its whole setup for the
  site's `content` MCP on a page, the `dev` one in the workflow builder, then that address, on
  that site only, and nothing for a site whose MCP is off or whose address is not known.
  """
  # The settings memory and the builder's event are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.{Connect, Settings}
  alias MishkaCmsCore.Builder.Events
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings, as: CoreSettings
  alias MishkaCmsCore.Test.Admin

  setup do
    site = create_site!(host: "agents#{System.unique_integer([:positive])}.test", active: true)
    Admin.cache_site(site)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    on_exit(fn ->
      SettingsState.delete(site.id, Settings.group_off_key("content"))
      SettingsState.delete(site.id, Settings.group_off_key("dev"))
    end)

    %{site: site}
  end

  defp entries(site_id, section \\ :page),
    do:
      Events.transform("builder:agent:connect", %{
        section: section,
        resource_id: Ecto.UUID.generate(),
        site_id: site_id,
        actor: nil,
        on?: true,
        entries: []
      }).entries

  test "a picker of every agent, each with its whole setup for the site's content MCP, then the address",
       %{site: site} do
    assert [%{label: picker, choices: choices}, %{label: label, value: address}] =
             entries(site.id)

    assert is_binary(picker) and picker != "" and is_binary(label) and label != ""
    assert address =~ site.host
    assert String.ends_with?(address, "/mcp/content")

    assert Enum.map(choices, & &1.key) == Enum.map(Connect.agents(), & &1.key)

    for %{key: key, label: name, blocks: blocks} <- choices do
      agent = Connect.agent(Connect.agents(), key)

      setup = %{
        address: address,
        name: Connect.client_name(site.id, "content"),
        way: :browser,
        registration?: false
      }

      assert name == Gettext.dgettext(MishkaCmsCore.Gettext, "default", agent.label)
      assert blocks == Connect.lines(agent, setup)
      assert Enum.any?(blocks, &(!&1[:note] and &1.text =~ address))
    end
  end

  test "Cursor's browser sign-in follows the site's registration switch", %{site: site} do
    cursor = fn ->
      [%{choices: choices} | _address] = entries(site.id)
      Enum.find(choices, &(&1.key == "cursor")).blocks
    end

    off = cursor.()
    CoreSettings.put(Settings.keys().registration, true, site_id: site.id)
    on_exit(fn -> SettingsState.delete(site.id, Settings.keys().registration) end)

    assert off != cursor.()
  end

  test "the workflow builder names the dev MCP, whose tools edit a workflow", %{site: site} do
    assert [%{choices: choices}, %{value: address}] =
             entries(site.id, {:kind, MishkaAutomationWeb.Builder.WorkflowKind.key()})

    assert String.ends_with?(address, "/mcp/dev")
    assert Enum.all?(choices, fn choice -> Enum.any?(choice.blocks, &(&1.text =~ address)) end)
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
