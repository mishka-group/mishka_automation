# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.CatalogMcpTest do
  @moduledoc """
  An MCP a site made is a tool group of that site's hub (#188, stage 1): the catalogue answers only
  its picked tools, and of them only what the caller may use now; a read-only MCP never offers a
  change; it is on its own site only; 50 tools are listed at once and 51 are searched; and a
  group in code still reads nothing more than before.
  """
  # The test's tools are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Hub

  alias MishkaAutomation.Hooks.HubMadeGroups
  alias MishkaAutomation.Hub.{Caller, Catalog, Group, Rules}
  alias MishkaAutomation.HubServer
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @area "admin:dashboard:automation:project"
  @manage "admin:dashboard:automation:hub:manage"
  @picked [
    "hub_test:project:read",
    "hub_test:project:update",
    "hub_test.my_projects",
    "outside:crm:find_contact",
    "gone:tool:read"
  ]

  setup do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!([@manage], site_id: site.id)
    staff = create_user_with_permissions!([@area], site_id: site.id)

    mcp =
      hub_mcp!(key: "shop", tools: @picked, reads_only: false, actor: admin, tenant: site.id)

    %{site: site, admin: admin, staff: staff, mcp: mcp}
  end

  defp caller(user, site, opts \\ []) do
    {:ok, caller} =
      Caller.builder(%{
        user: user,
        site_id: site.id,
        group: Keyword.get(opts, :group, "shop"),
        read_only: Keyword.get(opts, :read_only, false)
      })

    caller
  end

  defp names(tools), do: tools |> Enum.map(& &1.name) |> Enum.sort()

  defp outside_server!(site) do
    Ash.Seed.seed!(HubServer, %{
      site_id: site.id,
      name: "CRM",
      url: "https://crm.example.com/mcp",
      auth: "none",
      prefix: "crm",
      group: "dev",
      health: :healthy,
      tools: [
        %{
          "name" => "find_contact",
          "description" => "Finds a contact",
          "inputSchema" => %{"type" => "object"},
          "annotations" => %{"readOnlyHint" => true}
        }
      ]
    })
  end

  test "an MCP is a group of its site, built from its row", ctx do
    assert %Group{
             key: "shop",
             holds: :picked,
             mode: :full,
             open_to: :staff,
             access: :staff,
             reads_only: false
           } = group = Catalog.group(ctx.site.id, "shop")

    assert group.mcp_id == ctx.mcp.id and Group.made?(group)
    assert Catalog.at(ctx.site.id, "shop") == group
    assert "shop" in Enum.map(Catalog.groups(ctx.site.id), & &1.key)
    refute "shop" in Enum.map(Catalog.groups(), & &1.key)
    refute Group.made?(Catalog.group(ctx.site.id, "content"))
  end

  test "answers only its picked tools, of them what the caller may use", ctx do
    assert ctx.staff |> caller(ctx.site) |> Catalog.for("shop") |> names() ==
             ["hub_test.my_projects", "hub_test:project:read", "hub_test:project:update"]

    runner =
      create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

    assert runner |> caller(ctx.site) |> Catalog.for("shop") |> names() == [
             "hub_test.my_projects"
           ]
  end

  test "a picked tool off on the site, set to Never or gone is absent, and nothing fails", ctx do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    {:ok, _never} =
      StandIns.set_tool_policy(admin, ctx.site.id, Tools.of("hub_test:project:update"), :never)

    assert ctx.staff |> caller(ctx.site) |> Catalog.for("shop") |> names() ==
             ["hub_test.my_projects", "hub_test:project:read"]

    {:ok, _off} =
      MishkaCmsCore.Settings.put("mishka_automation.active", false, site_id: ctx.site.id)

    assert ctx.staff |> caller(ctx.site) |> Catalog.for("shop") == []
  end

  test "a picked outside tool is there for a person who may use that server", ctx do
    outside_server!(ctx.site)
    hub = create_user_with_permissions!(["admin:dashboard:automation:hub"], site_id: ctx.site.id)

    assert "outside:crm:find_contact" in (hub
                                          |> caller(ctx.site)
                                          |> Catalog.for("shop")
                                          |> names())

    refute "outside:crm:find_contact" in (ctx.staff
                                          |> caller(ctx.site)
                                          |> Catalog.for("shop")
                                          |> names())
  end

  test "a read-only MCP offers no change, even to a caller that may change things", ctx do
    hub_mcp!(key: "reads", tools: @picked, actor: ctx.admin, tenant: ctx.site.id)

    assert ctx.staff |> caller(ctx.site, group: "reads") |> Catalog.for("reads") |> names() ==
             ["hub_test.my_projects", "hub_test:project:read"]
  end

  test "a person who is not staff gets no change tool, whatever their key says", ctx do
    hub_mcp!(
      key: "all_of_it",
      tools: @picked,
      access: :everyone,
      reads_only: false,
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    buyer = create_user_with_permissions!([], site_id: ctx.site.id)

    assert buyer |> caller(ctx.site, group: "all_of_it") |> Catalog.for("all_of_it") |> names() ==
             ["hub_test.my_projects"]
  end

  test "is on its own site only", ctx do
    elsewhere = create_site!()
    :ok = Extensions.mark_installed!(elsewhere.id, :mishka_automation, "0.0.1")

    assert %{key: "shop"} = Catalog.at(ctx.site.id, "shop")
    assert Catalog.at(elsewhere.id, "shop") == nil
    assert Catalog.group(elsewhere.id, "shop") == nil
    staff = create_user_with_permissions!([@area], site_id: elsewhere.id)
    assert staff |> caller(elsewhere) |> Catalog.for("shop") == []
  end

  test "a paused MCP is no group of the hub", ctx do
    ctx.mcp
    |> Ash.Changeset.for_update(:pause, %{}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.update!()

    assert Catalog.at(ctx.site.id, "shop") == nil
    assert ctx.staff |> caller(ctx.site) |> Catalog.for("shop") == []
  end

  test "50 tools are listed at once, 51 are found", ctx do
    fifty = for n <- 1..50, do: "hub_test:tool:t#{n}"

    hub_mcp!(key: "fifty", tools: fifty, actor: ctx.admin, tenant: ctx.site.id)

    hub_mcp!(
      key: "more",
      tools: ["hub_test:tool:t51" | fifty],
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    assert %Group{mode: :full} = Catalog.group(ctx.site.id, "fifty")
    assert %Group{mode: :search} = Catalog.group(ctx.site.id, "more")
  end

  describe "what it reads" do
    # A test before this one may have changed a rule of All sites, so the next read takes them anew.
    setup ctx do
      _rules = Rules.of(ctx.site.id)
      :ok
    end

    test "a group in code reads nothing; a made MCP its one row", ctx do
      ref = watch_telemetry([HubMadeGroups.event()])

      assert {%Group{key: "content"}, []} = queries(fn -> Catalog.at(ctx.site.id, "content") end)

      assert {%Group{key: "shop"}, ["mishka_automation_hub_mcps"]} =
               queries(fn -> Catalog.at(ctx.site.id, "shop") end)

      site_id = ctx.site.id
      assert_received {_event, ^ref, %{count: 1}, %{site_id: ^site_id, only: "shop"}}
      refute_received {_event, ^ref, _measurements, %{only: "content"}}
    end

    test "for/2 on a group in code reads what it read before; on a made MCP one read more", ctx do
      staff = caller(ctx.staff, ctx.site, group: "dev")
      {_found, built_in} = queries(fn -> Catalog.for(staff, "dev") end)
      assert built_in == ["mishka_automation_hub_servers"]

      {_found, made} = queries(fn -> Catalog.for(caller(ctx.staff, ctx.site), "shop") end)
      assert Enum.sort(made) == ["mishka_automation_hub_mcps", "mishka_automation_hub_servers"]
    end

    test "a caller that carries the group the door read reads it no more", ctx do
      group = Catalog.group(ctx.site.id, "shop")
      carried = %{caller(ctx.staff, ctx.site) | tool_group: group}

      {_found, read} = queries(fn -> Catalog.for(carried, "shop") end)
      assert read == ["mishka_automation_hub_servers"]
    end

    test "the list of a site's groups reads its MCPs in one query", ctx do
      hub_mcp!(key: "docs", tools: @picked, actor: ctx.admin, tenant: ctx.site.id)

      assert {groups, ["mishka_automation_hub_mcps"]} =
               queries(fn -> Catalog.groups(ctx.site.id) end)

      assert ["docs", "shop"] -- Enum.map(groups, & &1.key) == []
    end
  end
end
