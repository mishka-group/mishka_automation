# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ProvisionTest do
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Provision
  alias MishkaCmsCore.Accounts.Permission
  alias MishkaCmsCore.Runtime.{ExtensionProvision, Seo}
  alias MishkaCmsCore.Runtime.Handlers.UiKitUpgrade

  @site_admin "admin:dashboard:runtime:site"
  @writer ~w(admin:dashboard:runtime:site admin:dashboard:runtime:component admin:dashboard:runtime:page)

  defp names do
    wanted = Enum.map(Provision.permissions(), &elem(&1, 0))

    Permission
    |> Ash.Query.filter(name in ^wanted)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  test "its manifest lists the permission names it ships, both wildcards, every area, the hub's and Elixir's" do
    names = Enum.map(Provision.manifest().permissions, &elem(&1, 0))

    assert Provision.manifest().app == :mishka_automation
    assert names == Enum.map(Provision.permissions(), &elem(&1, 0))
    assert length(names) == 26

    for name <- ~w(hub hub:keys hub:manage),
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

  test "an admin of the site creates the permission names, the kit and the Agent access page once" do
    site = create_site!()
    admin = create_user_with_permissions!(@writer, site_id: site.id)

    assert %{permissions: created, components: ["automation-agent-access"], pages: [path]} =
             Provision.install(site.id, admin)

    assert path == Provision.page_path()
    assert Enum.sort(created) == Enum.sort(Enum.map(Provision.permissions(), &elem(&1, 0)))
    assert names() == Enum.sort(created)

    assert [%{extra: %{"signed_in_only" => true}, section: "mishka_automation"}] =
             MishkaCmsCore.Runtime.Page
             |> Ash.Query.filter(path == ^path)
             |> Ash.read!(authorize?: false, tenant: site.id)

    assert %{permissions: [], components: [], pages: []} = Provision.install(site.id, admin)
  end

  test "the Agent access page shows no record, so its head asks no permission" do
    site = create_site!()
    admin = create_user_with_permissions!(@writer, site_id: site.id)
    %{pages: [path]} = Provision.install(site.id, admin)

    [page] =
      MishkaCmsCore.Runtime.Page
      |> Ash.Query.filter(path == ^path)
      |> Ash.read!(authorize?: false, tenant: site.id)

    assert Seo.record_of(page.extra) == nil

    assert %{permissions: []} =
             Seo.resolve(page, site_id: site.id, record: Seo.record_of(page.extra))

    assert Provision.agent_access_path(site.id) == path
  end

  test "finds the Agent access page by what it is after the owner moves it" do
    site = create_site!()
    admin = create_user_with_permissions!(@writer, site_id: site.id)
    %{pages: [path]} = Provision.install(site.id, admin)

    [page] =
      MishkaCmsCore.Runtime.Page
      |> Ash.Query.filter(path == ^path)
      |> Ash.read!(authorize?: false, tenant: site.id)

    page
    |> Ash.Changeset.for_update(:update, %{path: "/me/agents"}, authorize?: false)
    |> Ash.update!(authorize?: false)

    assert Provision.agent_access_path(site.id) == "/me/agents"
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

  test "the kit's words are MF2 messages, with no gettext %{name} placeholder" do
    [component] = bundle()["components"]
    code = Enum.map_join(component["helpers"], "\n", & &1["code"])

    assert Regex.scan(~r/gettext\("[^"]*%\{\w+\}/, component["template"] <> code) == []
  end

  @tag :tmp_dir
  test "a site on the earlier Agent access block is offered the new one by Check for updates",
       %{tmp_dir: dir} do
    site = create_site!()
    admin = create_user_with_permissions!(@writer, site_id: site.id)
    earlier = Path.join(dir, "mishka_automation.json")
    File.write!(earlier, Jason.encode!(earlier_bundle()))

    ExtensionProvision.ensure!(
      %{Provision.manifest() | bundle_path: earlier},
      site.id,
      %{},
      actor: admin
    )

    assert {:ok, plan} = UiKitUpgrade.plan(Provision.bundle_path(), site.id, admin)
    assert Enum.map(plan.outdated, & &1.name) == ["automation-agent-access"]

    assert {:ok, %{updated: ["automation-agent-access"]}} =
             UiKitUpgrade.upgrade!(Provision.bundle_path(), site.id, actor: admin)

    assert {:ok, %{outdated: [], current: [_current]}} =
             UiKitUpgrade.plan(Provision.bundle_path(), site.id, admin)
  end

  defp bundle, do: Provision.bundle_path() |> File.read!() |> Jason.decode!()

  # The block as it shipped before its words were MF2 messages and its refusals went under each input.
  defp earlier_bundle do
    Map.update!(bundle(), "components", fn [component] ->
      [Map.update!(component, "template", &Regex.replace(~r/\{\$(\w+)\}/, &1, "%{\\1}"))]
    end)
  end
end
