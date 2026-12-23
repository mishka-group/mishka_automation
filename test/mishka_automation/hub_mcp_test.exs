# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubMcpTest do
  @moduledoc """
  An MCP an admin makes on the hub (#188, stage 1): who may make, change, pause and remove one, on
  which site; its key is never one of the hub's own, never taken twice on a site and never
  changed; its tools are 1 to 200 names of a tool's shape; removing it revokes its keys in the same
  action; every change is announced on the site's topic.
  """
  # Marking Automation installed refreshes the settings cache from its own process.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Hub

  alias MishkaAutomation.HubClient
  alias MishkaAutomation.HubMcp
  alias MishkaAutomation.Resources.Changes.HubMcpRemove
  alias MishkaCmsCore.Install.Extensions

  @manage "admin:dashboard:automation:hub:manage"
  @tools ["hub_test:project:read", "hub_test.my_projects"]

  setup do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!([@manage], site_id: site.id)
    %{site: site, admin: admin}
  end

  defp add(input, actor, tenant) do
    HubMcp
    |> Ash.Changeset.for_create(:add, Map.merge(%{name: "The shop", tools: @tools}, input),
      actor: actor,
      tenant: tenant
    )
    |> Ash.create()
  end

  test "an MCP another tab removed since it was read is not removed again", ctx do
    {:ok, mcp} = add(%{key: "shop"}, ctx.admin, ctx.site.id)
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    remove =
      &(mcp |> Ash.Changeset.for_destroy(:remove, %{why: &1}, opts) |> Ash.destroy())

    archived_at = fn -> Ash.get!(HubMcp, mcp.id, [action: :archived] ++ opts).archived_at end

    assert :ok = remove.("First")
    first = archived_at.()
    assert {:error, %{errors: [%Ash.Error.Changes.StaleRecord{}]}} = remove.("Again")
    assert archived_at.() == first
  end

  defp errors(%{errors: errors}),
    do: Enum.map(errors, &{Map.get(&1, :field), Map.get(&1, :message)})

  describe "who may do what" do
    test "a holder of the hub's manage area makes, edits, pauses, resumes and removes one of their site",
         ctx do
      assert {:ok, %HubMcp{key: "shop", reads_only: true, access: :staff} = mcp} =
               add(%{key: "shop"}, ctx.admin, ctx.site.id)

      assert mcp.site_id == ctx.site.id and mcp.made_by_id == ctx.admin.id

      assert {:ok, %{name: "Shop reads", tools: ["hub_test:project:read"]} = mcp} =
               mcp
               |> Ash.Changeset.for_update(
                 :edit,
                 %{name: "Shop reads", tools: ["hub_test:project:read"]},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.update()

      assert {:ok, %{paused_at: %DateTime{}} = mcp} =
               mcp
               |> Ash.Changeset.for_update(:pause, %{}, actor: ctx.admin, tenant: ctx.site.id)
               |> Ash.update()

      assert {:ok, %{paused_at: nil} = mcp} =
               mcp
               |> Ash.Changeset.for_update(:resume, %{}, actor: ctx.admin, tenant: ctx.site.id)
               |> Ash.update()

      assert :ok =
               mcp
               |> Ash.Changeset.for_destroy(:remove, %{why: "Done with it"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.destroy()

      assert Ash.read!(HubMcp, tenant: ctx.site.id, authorize?: false) == []
    end

    test "someone without the manage area is refused", ctx do
      runner =
        create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

      assert {:error, %Ash.Error.Forbidden{}} = add(%{key: "shop"}, runner, ctx.site.id)
    end

    test "another site's admin reads none and changes none", ctx do
      mcp = hub_mcp!(key: "shop", tools: @tools, actor: ctx.admin, tenant: ctx.site.id)

      elsewhere = create_site!()
      :ok = Extensions.mark_installed!(elsewhere.id, :mishka_automation, "0.0.1")
      stranger = create_user_with_permissions!([@manage], site_id: elsewhere.id)

      assert {:ok, []} = Ash.read(HubMcp, actor: stranger, tenant: elsewhere.id)

      assert {:ok, []} = Ash.read(HubMcp, actor: stranger, tenant: ctx.site.id)

      assert {:error, _refused} =
               mcp
               |> Ash.Changeset.for_update(:pause, %{}, actor: stranger, tenant: ctx.site.id)
               |> Ash.update()

      assert {:error, _refused} =
               mcp
               |> Ash.Changeset.for_destroy(:remove, %{why: "mine now"},
                 actor: stranger,
                 tenant: ctx.site.id
               )
               |> Ash.destroy()

      assert [%{paused_at: nil}] = Ash.read!(HubMcp, tenant: ctx.site.id, authorize?: false)
    end

    test "a master makes one on any site, and names it", ctx do
      master =
        MishkaCmsCore.Test.Admin.create_admin(
          "mcp-#{System.unique_integer([:positive])}@example.com"
        )

      assert {:error, _no_site} =
               HubMcp
               |> Ash.Changeset.for_create(
                 :master_add,
                 %{key: "shop", name: "Shop", tools: @tools},
                 actor: master
               )
               |> Ash.create()

      assert {:ok, %HubMcp{site_id: site_id}} =
               HubMcp
               |> Ash.Changeset.for_create(
                 :master_add,
                 %{site_id: ctx.site.id, key: "shop", name: "Shop", tools: @tools},
                 actor: master
               )
               |> Ash.create()

      assert site_id == ctx.site.id

      assert %HubMcp{key: "docs"} =
               hub_mcp!(key: "docs", tools: @tools, actor: master, tenant: ctx.site.id)
    end
  end

  describe "the key" do
    test "a key or address of a group in code is refused with a sentence", ctx do
      for key <- ["content", "all"] do
        assert {:error, error} = add(%{key: key}, ctx.admin, ctx.site.id)
        assert [{:key, message}] = errors(error)
        assert message =~ words("/mcp/#{key}")
      end
    end

    test "a site has one MCP of a key; another site may take it too", ctx do
      assert {:ok, _shop} = add(%{key: "shop"}, ctx.admin, ctx.site.id)
      assert {:error, error} = add(%{key: "shop"}, ctx.admin, ctx.site.id)
      assert [{:key, _taken}] = errors(error)

      elsewhere = create_site!()
      :ok = Extensions.mark_installed!(elsewhere.id, :mishka_automation, "0.0.1")
      other = create_user_with_permissions!([@manage], site_id: elsewhere.id)
      assert {:ok, %HubMcp{key: "shop"}} = add(%{key: "shop"}, other, elsewhere.id)
    end

    test "a paused MCP still holds its key", ctx do
      {:ok, shop} = add(%{key: "shop"}, ctx.admin, ctx.site.id)

      shop
      |> Ash.Changeset.for_update(:pause, %{}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.update!()

      assert {:error, _taken} = add(%{key: "shop"}, ctx.admin, ctx.site.id)
    end

    test "a key is small letters, digits, _ and -, starting with a letter, 40 at most", ctx do
      bad = ["Shop", "-shop", "shop-", "the--shop", "1shop", "_shop", "a b", "shop.x"]

      for key <- [String.duplicate("a", 41) | bad] do
        assert {:error, _bad} = add(%{key: key}, ctx.admin, ctx.site.id)
      end

      for key <- ["the-shop", "shop_orders-2", "a-b-c"] do
        assert {:ok, %HubMcp{key: ^key}} = add(%{key: key}, ctx.admin, ctx.site.id)
      end
    end

    test "a bad key is told in one plain sentence", ctx do
      assert {:error, error} = add(%{key: "the--shop"}, ctx.admin, ctx.site.id)

      assert [{:key, sentence}] = errors(error)
      assert sentence =~ "Small letters, digits, _ and -, starting with a letter"
    end

    test "a hyphened key is served at its address, signed in by its scope and named by agents",
         ctx do
      {:ok, mcp} = add(%{key: "shop-orders"}, ctx.admin, ctx.site.id)

      assert %MishkaAutomation.Hub.Group{key: "shop-orders", mcp_id: id} =
               MishkaAutomation.Hub.Catalog.at(ctx.site.id, "shop-orders")

      assert id == mcp.id

      assert {:ok, [{%{key: "shop-orders"}, :write}]} =
               MishkaAutomation.Hub.OAuth.groups_of("mcp:shop-orders:write", ctx.site.id)
    end

    test "a name is 80 letters at most, told in one plain sentence", ctx do
      assert {:ok, _fits} =
               add(%{key: "fits", name: String.duplicate("a", 80)}, ctx.admin, ctx.site.id)

      assert {:error, error} =
               add(%{key: "long", name: String.duplicate("a", 230)}, ctx.admin, ctx.site.id)

      assert [{:name, "A name is 80 letters at most."}] = errors(error)
    end

    test "Edit never changes the key", ctx do
      {:ok, shop} = add(%{key: "shop"}, ctx.admin, ctx.site.id)

      assert {:error, _not_accepted} =
               shop
               |> Ash.Changeset.for_update(:edit, %{key: "store"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.update()
    end

    test "a site without Automation makes none", ctx do
      bare = create_site!()
      admin = create_user_with_permissions!([@manage], site_id: bare.id)
      assert {:error, _closed} = add(%{key: "shop"}, admin, bare.id)
      assert {:ok, _here} = add(%{key: "shop"}, ctx.admin, ctx.site.id)
    end
  end

  describe "the tools" do
    test "none, more than 200, or a name of no tool's shape is refused", ctx do
      many = for n <- 1..201, do: "hub_test:tool:t#{n}"

      for tools <- [[], many, ["no shape"], ["Blog:Post:Read"], ["alone"]] do
        assert {:error, error} = add(%{key: "shop", tools: tools}, ctx.admin, ctx.site.id)
        assert [{:tools, _sentence}] = errors(error)
      end

      assert {:ok, %{tools: tools}} =
               add(%{key: "shop", tools: Enum.take(many, 200)}, ctx.admin, ctx.site.id)

      assert length(tools) == 200
    end

    test "a name that is not a tool on the site is kept: it is offered once it is there", ctx do
      assert {:ok, %{tools: ["outside:crm:find_contact"]}} =
               add(%{key: "shop", tools: ["outside:crm:find_contact"]}, ctx.admin, ctx.site.id)
    end
  end

  describe "removing" do
    test "revokes every live key and sign-in of its address with the reason, in the one action",
         ctx do
      keys =
        create_user_with_permissions!([@manage, "admin:dashboard:automation:hub:keys"],
          site_id: ctx.site.id
        )

      mcp = hub_mcp!(key: "shop", tools: @tools, actor: keys, tenant: ctx.site.id)
      shop_key = hub_key!(group: "shop", actor: keys, tenant: ctx.site.id)
      read_key = hub_key!(group: "read", actor: keys, tenant: ctx.site.id)
      ref = watch_telemetry([HubMcpRemove.event()])

      :ok =
        mcp
        |> Ash.Changeset.for_destroy(:remove, %{why: "Closed the shop"},
          actor: keys,
          tenant: ctx.site.id
        )
        |> Ash.destroy()

      revoked = Ash.get!(HubClient, shop_key.id, tenant: ctx.site.id, authorize?: false)
      assert %DateTime{} = revoked.revoked_at
      assert revoked.revoked_why =~ "Closed the shop"

      assert %{revoked_at: nil} =
               Ash.get!(HubClient, read_key.id, tenant: ctx.site.id, authorize?: false)

      mcp_id = mcp.id

      assert_received {_event, ^ref, %{revoked: 1}, %{mcp_id: ^mcp_id, key: "shop"}}
    end

    test "needs a reason", ctx do
      mcp = hub_mcp!(key: "shop", tools: @tools, actor: ctx.admin, tenant: ctx.site.id)

      assert {:error, _no_reason} =
               mcp
               |> Ash.Changeset.for_destroy(:remove, %{}, actor: ctx.admin, tenant: ctx.site.id)
               |> Ash.destroy()
    end
  end

  test "every change is announced on the site's topic", ctx do
    for event <- ~w(created updated destroyed),
        do:
          Phoenix.PubSub.subscribe(
            MishkaCmsCore.PubSub,
            "automation:hub_mcps:#{ctx.site.id}:#{event}"
          )

    mcp = hub_mcp!(key: "shop", tools: @tools, actor: ctx.admin, tenant: ctx.site.id)

    created = "automation:hub_mcps:#{ctx.site.id}:created"

    assert_receive %Phoenix.Socket.Broadcast{
      topic: ^created,
      payload: %{data: %HubMcp{key: "shop"}}
    }

    mcp
    |> Ash.Changeset.for_update(:pause, %{}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.update!()

    updated = "automation:hub_mcps:#{ctx.site.id}:updated"

    assert_receive %Phoenix.Socket.Broadcast{
      topic: ^updated,
      payload: %{data: %HubMcp{paused_at: %DateTime{}}}
    }

    :ok =
      mcp
      |> Ash.Changeset.for_destroy(:remove, %{why: "gone"}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.destroy()

    destroyed = "automation:hub_mcps:#{ctx.site.id}:destroyed"
    assert_receive %Phoenix.Socket.Broadcast{topic: ^destroyed}

    assert MishkaAutomation.Topics.hub_mcps(ctx.site.id) ==
             for(
               e <- ~w(created updated destroyed),
               do: "automation:hub_mcps:#{ctx.site.id}:#{e}"
             )
  end
end
