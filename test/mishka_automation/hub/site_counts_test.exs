# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.SiteCountsTest do
  @moduledoc """
  Every count of a site's tools a person reads comes from the one site-aware list
  (`MishkaAutomation.Hub.Catalog.site_tools/2`, `site_library/2`, as the site admin reads them): the hub page's total and the
  New MCP picker's list agree, and a built-in MCP's card, its own page and the key form's choice
  count the same tools, whatever the site turned off or set to Never, an outside server's
  included (#188).
  """
  # Marking Automation installed refreshes the settings cache from its own process.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.Hub.Page.{Facts, McpPage}
  alias MishkaAutomation.HubServer
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  setup do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:automation:hub:manage"],
        site_id: site.id
      )

    Ash.Seed.seed!(HubServer, %{
      site_id: site.id,
      name: "notes",
      url: "https://notes.example/mcp",
      auth: "none",
      prefix: "notes",
      group: "content",
      health: :healthy,
      tools: [%{"name" => "list_notes", "annotations" => %{"readOnlyHint" => true}}]
    })

    {:ok, _never} =
      StandIns.set_tool_policy(admin, site.id, Tools.of("hub_test:project:read"), :never)

    {:ok, _off} = StandIns.set_tool(admin, site.id, Tools.of("hub_test:project:update"), false)

    %{site: site, admin: admin}
  end

  defp option_count(site_id, key) do
    [label: label, value: ^key, description: _summary] =
      site_id |> Facts.group_options(nil) |> Enum.find(&(&1[:value] == key))

    [_whole, count] = Regex.run(~r/(\d+) tools/, MishkaCmsCore.Test.Text.unmarked(label))
    String.to_integer(count)
  end

  test "the hub's total is the picker's list: what the site offers, not what is turned off",
       ctx do
    {:ok, facts} = Facts.read(ctx.admin, ctx.site.id, "http://localhost")
    picker = Catalog.site_library(ctx.site.id, ctx.admin)
    names = MapSet.new(picker, & &1.name)

    assert facts.tools == length(picker)
    assert facts.tools == Catalog.count(Catalog.site_tools(ctx.site.id, ctx.admin)).tools
    assert "outside:notes:list_notes" in names
    refute "hub_test:project:read" in names
    refute "hub_test:project:update" in names
    assert "hub_test:project:create" in names
  end

  test "the servers list adds up to the picker's All N, each row counting what the site offers",
       ctx do
    {:ok, facts} = Facts.read(ctx.admin, ctx.site.id, "http://localhost")
    picker = Catalog.site_library(ctx.site.id, ctx.admin)
    offered = Catalog.site_tools(ctx.site.id, ctx.admin)
    inside = facts.server_rows |> Enum.map(& &1.tools) |> Enum.sum()
    outside = Enum.count(picker, &String.starts_with?(&1.name, "outside:"))

    assert inside + outside == length(picker)
    assert inside + outside == facts.tools

    for row <- facts.server_rows do
      assert row.tools == Enum.count(offered, &(&1.source == row.name)), "#{row.name} disagrees"
    end

    # What a server row leaves out is either off here or a person's (#201).
    held_back = Enum.filter(facts.server_rows, &(&1.off + &1.person > 0))
    assert held_back != []

    assert Enum.sum(Enum.map(held_back, &(&1.off + &1.person))) ==
             length(Catalog.seen_by(Catalog.tools(), ctx.admin)) - inside
  end

  test "a built-in MCP's card, its page and the key form count the same tools", ctx do
    {:ok, %{groups: groups}} = Facts.read(ctx.admin, ctx.site.id, "http://localhost")

    for key <- ~w(content dev all) do
      card = Enum.find(groups, &(&1.key == key))
      {:ok, page} = McpPage.read(ctx.admin, key)

      assert card.tools == length(page.tools), "the #{key} card and page disagree"
      assert card.tools == option_count(ctx.site.id, key), "the #{key} key form disagrees"
    end

    {:ok, content} = McpPage.read(ctx.admin, "content")
    names = Enum.map(content.tools, & &1.name)

    assert "outside:notes:list_notes" in names
    refute "hub_test:project:read" in names
  end
end
