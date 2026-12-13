# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubGroupOffTest do
  @moduledoc """
  A built-in MCP turned off and on per site (#198, ADR 0028): off, it leaves the site's catalogue,
  its address answers 404 to a key that used it while another site keeps it, and the same key
  works again once it is on; a site's own value wins over All sites' both ways; the switch is
  refused across sites, without the manage area, for the group new keys start on and for a key
  that is no built-in MCP; a made MCP never takes an off one's key; each switch is one line of the
  activity log and one settings message.
  """
  use MishkaAutomation.Test.HubPageCase

  import MishkaAutomation.Test.Hub, only: [call_hub: 4, hub_answer: 1]

  require Ash.Query

  alias MishkaAutomation.Hub.{Catalog, Settings}
  alias MishkaAutomation.ToolChange
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Test.Factory

  setup %{site: site} do
    on_exit(fn ->
      for key <- ~w(all read content dev account),
          site_id <- [nil, site.id],
          do: SettingsState.delete(site_id, Settings.group_off_key(key))
    end)
  end

  defp list(token, path, host \\ "localhost"),
    do: host |> build_conn_for_host() |> call_hub(token, path, "tools/list") |> hub_answer()

  defp switch(group, off, actor, tenant),
    do: MishkaAutomation.switch_hub_group(group, off, actor: actor, tenant: tenant)

  defp other_site! do
    other =
      Factory.create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)

    cache_site(other)
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

    admin =
      Factory.create_user_with_permissions!(
        ["admin:dashboard:automation:hub:keys", "admin:dashboard:automation:hub:manage"],
        site_id: other.id
      )

    {other, admin}
  end

  defp keys(groups), do: Enum.map(groups, & &1.key)

  describe "off on one site" do
    test "it leaves the catalogue and answers 404 to its key; another site keeps it; on again the key works",
         ctx do
      key = hub_key!(ctx, name: "content-key", group: "content")
      token = key.__metadata__.token
      {other, other_admin} = other_site!()

      far =
        hub_key!(%{site: other, site_admin: other_admin}, name: "far-content", group: "content")

      assert {200, _tools} = list(token, "content")

      assert {:ok, %ToolChange{kind: :group_off, tool: "mcp:content"}} =
               switch("content", true, ctx.site_admin, ctx.site.id)

      assert Settings.group_off?("content", ctx.site.id)
      refute "content" in keys(Catalog.groups(ctx.site.id))
      assert Catalog.group(ctx.site.id, "content") == nil
      assert "content" in keys(Catalog.groups(other.id))
      assert {404, _missing} = list(token, "content")
      assert {200, _tools} = list(far.__metadata__.token, "content", other.host)

      assert {:ok, %ToolChange{kind: :group_on}} =
               switch("content", false, ctx.site_admin, ctx.site.id)

      assert {200, _tools} = list(token, "content")
    end

    test "the groups in code with no site are every one, off or not, and a made MCP never takes an off one's key",
         ctx do
      {:ok, _line} = switch("content", true, ctx.site_admin, ctx.site.id)

      assert "content" in keys(Catalog.groups())
      assert %{key: "content"} = Catalog.holder(ctx.site.id, "content")

      assert {:error, _taken} =
               MishkaAutomation.HubMcp
               |> Ash.Changeset.for_create(
                 :add,
                 %{key: "content", name: "Mine", tools: ["workflows.read"]},
                 actor: ctx.site_admin,
                 tenant: ctx.site.id
               )
               |> Ash.create()
    end

    test "each switch announces the setting on the site's topic and keeps a line of the activity log",
         ctx do
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "automation:settings:" <> ctx.site.id)
      key = Settings.group_off_key("dev")
      site_id = ctx.site.id

      {:ok, _line} = switch("dev", true, ctx.site_admin, site_id)
      assert_receive {:automation_settings, ^site_id, ^key}

      {:ok, _line} = switch("dev", false, ctx.site_admin, site_id)
      assert_receive {:automation_settings, ^site_id, ^key}

      lines =
        ToolChange
        |> Ash.Query.filter(tool == "mcp:dev")
        |> Ash.read!(tenant: site_id, authorize?: false)

      assert lines |> Enum.map(& &1.kind) |> Enum.sort() == [:group_off, :group_on]
      assert Enum.all?(lines, &(&1.by_id == ctx.site_admin.id))
    end
  end

  describe "All sites and a site" do
    test "a site's own value wins over All sites' in both directions", ctx do
      site_id = ctx.site.id
      {other, _admin} = other_site!()

      {:ok, _line} = switch("dev", true, ctx.master, nil)
      assert Settings.group_off?("dev", site_id) and Settings.group_off?("dev", other.id)

      {:ok, _line} = switch("dev", false, ctx.site_admin, site_id)
      refute Settings.group_off?("dev", site_id)
      assert "dev" in keys(Catalog.groups(site_id))
      refute "dev" in keys(Catalog.groups(other.id))

      {:ok, _line} = switch("dev", false, ctx.master, nil)
      {:ok, _line} = switch("dev", true, ctx.site_admin, site_id)
      assert Settings.group_off?("dev", site_id)
      refute Settings.group_off?("dev", other.id)
    end
  end

  describe "refused" do
    test "a site's person on another site, and anyone without the manage area", ctx do
      {other, _admin} = other_site!()

      assert {:error, error} = switch("dev", true, ctx.site_admin, other.id)
      assert Exception.message(error) =~ "only on your own site"
      refute Settings.group_off?("dev", other.id)

      keys_only =
        Factory.create_user_with_permissions!(["admin:dashboard:automation:hub:keys"],
          site_id: ctx.site.id
        )

      assert {:error, %Ash.Error.Forbidden{}} = switch("dev", true, keys_only, ctx.site.id)
      refute Settings.group_off?("dev", ctx.site.id)
    end

    test "the group new keys start on stays on, and a key that is no built-in MCP is refused",
         ctx do
      assert Settings.key_defaults(ctx.site.id).group == "read"
      assert {:error, error} = switch("read", true, ctx.site_admin, ctx.site.id)
      assert Exception.message(error) =~ "New keys start on this MCP"
      refute Settings.group_off?("read", ctx.site.id)

      assert {:error, error} = switch("nope", true, ctx.site_admin, ctx.site.id)
      assert Exception.message(error) =~ "no built-in MCP"
      assert {:ok, _line} = switch("read", false, ctx.site_admin, ctx.site.id)
    end
  end
end
