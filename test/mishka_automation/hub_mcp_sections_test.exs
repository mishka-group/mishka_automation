# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubMcpSectionsTest do
  @moduledoc """
  An MCP made of whole sections (ADR 0035): whole extensions (`apps`) and whole tool groups
  (`tool_groups`) beside hand-picked tools, less its `excludes`; a master's tools join by a
  section only with `master_tools`, which only a master sets. A tool an extension adds later is
  in the MCP with no edit; an excluded one is `not_found` at the door. A whole outside server
  (`servers`) of the site holds every tool it lists, a later one too. An MCP open to anyone stays
  picked by name.
  """
  # Plugins on "hub:tools" and the settings cache belong to the node.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua, only: [caller: 3]

  alias MishkaAutomation.Hub.{Catalog, Group}
  alias MishkaAutomation.{HubMcp, HubServer}
  alias MishkaCmsCore.Install.Extensions

  @manage "admin:dashboard:automation:hub:manage"

  setup do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!([@manage], site_id: site.id)

    master =
      MishkaCmsCore.Test.Admin.create_admin(
        "sect-#{System.unique_integer([:positive])}@example.com"
      )

    %{site: site, admin: admin, master: master}
  end

  defp add(input, actor, site) do
    HubMcp
    |> Ash.Changeset.for_create(:add, Map.merge(%{name: "Sections", key: "sect"}, input),
      actor: actor,
      tenant: site.id
    )
    |> Ash.create()
  end

  defp sentences(%{errors: errors}), do: Enum.map(errors, &{Map.get(&1, :field), &1.message})

  defp names(caller, key), do: caller |> Catalog.for(key) |> MapSet.new(& &1.name)

  test "core without runtime: a whole extension less a pattern, with no tool picked", ctx do
    assert {:ok, %HubMcp{apps: [:mishka_cms_core], excludes: ["runtime:*"], tools: []} = mcp} =
             add(%{apps: [:mishka_cms_core], excludes: ["runtime:*"]}, ctx.master, ctx.site)

    assert %Group{holds: :sections} = Catalog.made_group(mcp)

    names = names(caller(ctx.master, ctx.site.id, group: "sect"), "sect")
    assert Enum.any?(names, &String.starts_with?(&1, "accounts:"))
    refute Enum.any?(names, &String.starts_with?(&1, "runtime:"))
    refute Enum.any?(names, &String.starts_with?(&1, "automation:"))

    master_only = Catalog.master_only()
    assert MapSet.disjoint?(names, master_only)
  end

  test "a whole tool group holds every tool that carries its tag", ctx do
    assert {:ok, _mcp} = add(%{tool_groups: ["content"]}, ctx.admin, ctx.site)

    offered = names(caller(ctx.admin, ctx.site.id, group: "sect"), "sect")
    assert offered != MapSet.new()

    tagged =
      for %{group: "content", name: name} <- Catalog.tools(), into: MapSet.new(), do: name

    assert MapSet.subset?(offered, tagged)
  end

  test "an empty MCP is refused with one sentence", ctx do
    assert {:error, error} = add(%{}, ctx.admin, ctx.site)
    assert [{:tools, sentence}] = sentences(error)
    assert sentence =~ "extension"
  end

  test "an unknown extension, an unknown group or a bad exclude is refused", ctx do
    assert {:error, error} = add(%{apps: [:no_such_extension]}, ctx.admin, ctx.site)
    assert [{:apps, _sentence}] = sentences(error)

    assert {:error, error} = add(%{tool_groups: ["no-such-group"]}, ctx.admin, ctx.site)
    assert [{:tool_groups, _sentence}] = sentences(error)

    assert {:error, error} =
             add(%{apps: [:mishka_cms_core], excludes: ["Not A Tool!"]}, ctx.admin, ctx.site)

    assert [{:excludes, _sentence}] = sentences(error)
  end

  test "only a master brings in a master's tools by a section", ctx do
    assert {:error, error} =
             add(%{apps: [:mishka_cms_core], master_tools: true}, ctx.admin, ctx.site)

    assert [{:master_tools, _sentence}] = sentences(error)

    assert {:ok, mcp} = add(%{apps: [:mishka_cms_core], master_tools: true}, ctx.master, ctx.site)
    names = names(caller(ctx.master, ctx.site.id, group: "sect"), "sect")
    refute MapSet.disjoint?(names, Catalog.master_only())

    assert {:error, error} =
             mcp
             |> Ash.Changeset.for_update(:edit, %{master_tools: false},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
             |> Ash.update()

    assert [{:master_tools, _sentence}] = sentences(error)

    assert {:ok, %HubMcp{name: "Renamed", master_tools: true}} =
             mcp
             |> Ash.Changeset.for_update(:edit, %{name: "Renamed"},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
             |> Ash.update()
  end

  test "an MCP open to anyone is picked by name only", ctx do
    assert {:error, error} =
             add(%{apps: [:mishka_cms_core], access: :open, why: "public"}, ctx.admin, ctx.site)

    assert Enum.any?(sentences(error), fn {field, _sentence} -> field in [:apps, :access] end)
  end

  test "a tool an extension adds later is in the MCP with no edit", ctx do
    :ok = plug_in("hub:tools", MishkaAutomation.Test.Hooks.HubShopTools)
    assert {:ok, _mcp} = add(%{apps: [:mishka_automation_hub_shop]}, ctx.admin, ctx.site)

    caller = caller(ctx.admin, ctx.site.id, group: "sect")
    refute "hub_shop.my_receipts" in names(caller, "sect")

    :ok = plug_in("hub:tools", MishkaAutomation.Test.Hooks.HubShopLateTools)
    assert "hub_shop.my_receipts" in names(caller, "sect")
  end

  test "an excluded tool is not found at the door", ctx do
    assert {:ok, mcp} = add(%{apps: [:mishka_cms_core]}, ctx.master, ctx.site)
    caller = caller(ctx.master, ctx.site.id, group: "sect")
    [gone, kept | _rest] = caller |> names("sect") |> Enum.sort()

    assert {:ok, _mcp} =
             mcp
             |> Ash.Changeset.for_update(:edit, %{excludes: [gone]},
               actor: ctx.master,
               tenant: ctx.site.id
             )
             |> Ash.update()

    caller = caller(ctx.master, ctx.site.id, group: "sect")
    assert {:error, :not_found} = Catalog.verdict_of(caller, "sect", gone)
    assert {:ok, _tool, _verdict} = Catalog.verdict_of(caller, "sect", kept)
  end

  defp server!(site, prefix, tools) do
    Ash.Seed.seed!(HubServer, %{
      site_id: site.id,
      name: String.capitalize(prefix),
      url: "https://#{prefix}.example.com/mcp",
      auth: "none",
      prefix: prefix,
      health: :healthy,
      tools: Enum.map(tools, &%{"name" => &1, "annotations" => %{"readOnlyHint" => true}})
    })
  end

  describe "a whole outside server" do
    test "holds every tool it lists, a tool it lists later too, and no other server's", ctx do
      crm = server!(ctx.site, "crm", ["find_contact"])
      _mail = server!(ctx.site, "mail", ["list_mail"])

      assert {:ok, %HubMcp{servers: [id]} = mcp} =
               add(%{servers: [crm.id], reads_only: false}, ctx.admin, ctx.site)

      assert id == crm.id
      assert %Group{holds: :sections, servers: [^id]} = Catalog.made_group(mcp)

      # nobody confirmed that its tools only read, so they are changes (ADR 0046)
      caller = caller(ctx.admin, ctx.site.id, group: "sect", read_only: false)
      assert names(caller, "sect") == MapSet.new(["outside:crm:find_contact"])

      Ash.Seed.update!(crm, %{
        tools: [
          %{"name" => "find_contact", "annotations" => %{"readOnlyHint" => true}},
          %{"name" => "find_deal", "annotations" => %{"readOnlyHint" => true}}
        ]
      })

      assert names(caller, "sect") ==
               MapSet.new(["outside:crm:find_contact", "outside:crm:find_deal"])
    end

    test "is one of the site's own servers, not removed", ctx do
      other = server!(create_site!(), "elsewhere", ["find"])
      gone = server!(ctx.site, "gone", ["find"])
      Ash.Seed.update!(gone, %{removed_at: DateTime.utc_now()})

      for id <- [other.id, gone.id, Ecto.UUID.generate()] do
        assert {:error, error} = add(%{servers: [id]}, ctx.admin, ctx.site)
        assert [{:servers, _sentence}] = sentences(error)
      end
    end

    test "a server that is removed later stays on the MCP and offers nothing", ctx do
      crm = server!(ctx.site, "crm", ["find_contact"])
      assert {:ok, mcp} = add(%{servers: [crm.id], apps: [:mishka_cms_core]}, ctx.admin, ctx.site)
      Ash.Seed.update!(crm, %{removed_at: DateTime.utc_now()})

      assert {:ok, %HubMcp{servers: [_kept]}} =
               mcp
               |> Ash.Changeset.for_update(:edit, %{name: "Renamed"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.update()

      refute "outside:crm:find_contact" in names(
               caller(ctx.admin, ctx.site.id, group: "sect"),
               "sect"
             )
    end

    test "read only refuses a server whose every tool changes something", ctx do
      crm =
        Ash.Seed.seed!(HubServer, %{
          site_id: ctx.site.id,
          name: "Writer",
          url: "https://writer.example.com/mcp",
          auth: "none",
          prefix: "writer",
          health: :healthy,
          tools: [%{"name" => "send"}]
        })

      assert {:error, error} = add(%{servers: [crm.id], reads_only: true}, ctx.admin, ctx.site)
      assert [{:reads_only, _sentence}] = sentences(error)
    end

    test "an MCP open to anyone holds no whole server", ctx do
      crm = server!(ctx.site, "crm", ["find_contact"])

      assert {:error, error} =
               add(%{servers: [crm.id], access: :open, why: "public"}, ctx.admin, ctx.site)

      assert Enum.any?(sentences(error), fn {field, _sentence} -> field in [:apps, :servers] end)
    end
  end
end
