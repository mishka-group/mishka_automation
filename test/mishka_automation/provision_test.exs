# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ProvisionTest do
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Provision
  alias MishkaCmsCore.Accounts.Permission

  @site_admin "admin:dashboard:runtime:site"

  # A CMS Automation was never set up on: the suite stores its names before the first test.
  setup do
    Permission
    |> Ash.Query.filter(name in ^Enum.map(Provision.permissions(), &elem(&1, 0)))
    |> Ash.read!(authorize?: false)
    |> Enum.each(&Ash.destroy!(&1, authorize?: false))
  end

  defp names do
    wanted = Enum.map(Provision.permissions(), &elem(&1, 0))

    Permission
    |> Ash.Query.filter(name in ^wanted)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  test "its manifest lists the permission names it ships, both wildcards, every area, the hub's, Knowledge's, the evals', the checks', the bots', the chats', the coding agents' and Elixir's" do
    names = Enum.map(Provision.manifest().permissions, &elem(&1, 0))

    assert Provision.manifest().app == :mishka_automation
    assert names == Enum.map(Provision.permissions(), &elem(&1, 0))
    assert length(names) == 52

    for name <-
          ~w(hub hub:keys hub:manage knowledge knowledge:write knowledge:memory knowledge:share
             evals evals:write checks bots bots:write channels channels:write
             agents agents:write),
        surface <- ~w(dashboard api),
        do: assert("admin:#{surface}:automation:#{name}" in names)

    assert "admin:dashboard:automation:script" in names and "admin:api:automation:script" in names

    assert "admin:dashboard:automation:script_elixir" in names and
             "admin:api:automation:script_elixir" in names

    assert "admin:dashboard:automation:*" in names and "admin:api:automation:*" in names
  end

  test "is supervised and answers only its own install" do
    assert is_pid(Process.whereis(Provision))
    assert {:reply, %{key: "other"}} = Provision.call(%{key: "other"})
  end

  test "an admin of the site creates the permission names once, and nothing for the site's visitors" do
    site = create_site!()
    admin = create_user_with_permissions!([@site_admin], site_id: site.id)

    assert %{permissions: created, components: [], pages: [], snippets: []} =
             Provision.install(site.id, admin)

    assert Enum.sort(created) == Enum.sort(Enum.map(Provision.permissions(), &elem(&1, 0)))
    assert names() == Enum.sort(created)
    assert %{permissions: []} = Provision.install(site.id, admin)

    assert MishkaCmsCore.Runtime.Page
           |> Ash.Query.filter(section == "mishka_automation")
           |> Ash.read!(authorize?: false, tenant: site.id) == []

    assert Provision.allowed?(admin)
    refute Provision.allowed?(create_user!(site_id: site.id))
    refute Provision.allowed?(nil)
  end

  test "ships no page, block, header link or kit for a signed-in visitor's own agent keys" do
    refute Map.has_key?(Provision.manifest(), :bundle_path)
    refute Map.has_key?(Provision.manifest(), :pages)
    refute File.exists?(Application.app_dir(:mishka_automation, "priv/cms_ui_kits"))

    for extra <- Provision.config(:__initial__).extra,
        do: assert(Map.get(extra, :nav, []) == [])

    refute function_exported?(Provision, :agent_access_path, 1)
    refute Ash.Resource.Info.action(MishkaAutomation.HubClient, :issue_own)
    refute Code.ensure_loaded?(MishkaAutomation.Hub.Account)
  end

  test "refuses an admin of another site and a user without the site permission" do
    site = create_site!()
    other = create_site!()
    stranger = create_user_with_permissions!([@site_admin], site_id: other.id)
    nobody = create_user!(site_id: site.id)

    assert %{error: _} = Provision.install(site.id, stranger)
    assert %{error: message} = Provision.install(site.id, nobody)
    assert message =~ @site_admin
    assert names() == []
  end
end
