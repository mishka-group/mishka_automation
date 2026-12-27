# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PersonMcpsPageTest do
  @moduledoc """
  "MCPs they may use" on One person's Agent access (owner item 5): the built-in MCPs they may
  use through their permissions, the MCPs made on their site that they may use or whose list
  waits for them, each with how, their keys and calls, for a site admin and a master; live when a
  list or a key of theirs changes on the MCP page or anywhere else.
  """
  use MishkaAutomation.Test.HubPageCase

  import MishkaAutomation.Test.Hub,
    only: [hub_mcp!: 1, hub_mcp_person!: 3, close_to_site_users!: 1, open_to_site_users!: 2]

  alias MishkaAutomation.Dev.Generator
  require Ash.Query

  alias MishkaAutomation.Hub.Page.McpPage
  alias MishkaAutomation.{HubClient, HubMcp, HubMcpPerson}
  alias MishkaCmsCore.Accounts.AdminSite

  @tab "automation.person.agent_access"
  @tool "workflows.read"

  setup ctx do
    staff =
      create_user_with_permissions!(["admin:dashboard:automation:project"], site_id: ctx.site.id)

    member = create_user_with_permissions!([], site_id: ctx.site.id)
    project = create_project!(name: "Shop", actor: ctx.site_admin, tenant: ctx.site.id)

    [project_id: project.id, user_id: member.id, actor: ctx.site_admin, tenant: ctx.site.id]
    |> Generator.project_member()
    |> Generator.generate()

    mcps =
      for {key, access} <- [{"shop", :people}, {"desk", :staff}, {"lobby", :everyone}],
          into: %{},
          do: {key, mcp!(ctx, key, access)}

    %{staff: staff, member: member, mcps: mcps}
  end

  defp mcp!(ctx, key, access),
    do:
      hub_mcp!(
        key: key,
        name: String.capitalize(key),
        tools: [@tool],
        access: access,
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )

  defp open_tab(conn, person) do
    {:ok, view, _html} = open_hub(conn, :person, person, tab: @tab)
    render_async(view)
    render_async(view)
    view
  end

  defp row(key), do: "[data-testid=person-mcp-row][data-key='#{key}']"

  defp keys(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=person-mcp-row]")
    |> LazyHTML.attribute("data-key")
    |> Enum.sort()
  end

  # The change is broadcast before `fun` returns; the table hears it, then reads its rows in the
  # flush it sends itself, so the second render of each view is after that read.
  defp read_again(views, fun) do
    result = fun.()

    for view <- views do
      render(view)
      render(view)
    end

    result
  end

  test "lists how a staff member may use each MCP, for a site admin and a master", ctx do
    hub_mcp_person!(ctx.mcps["shop"], ctx.staff, actor: ctx.site_admin)

    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      view = open_tab(conn, ctx.staff)

      assert keys(view) == ["desk", "lobby", "shop"]
      assert has_element?(view, row("shop") <> "[data-how=listed]", "Listed")
      assert has_element?(view, row("desk") <> "[data-how=staff]", "Staff")
      assert has_element?(view, row("lobby") <> "[data-how=everyone]", "Everyone")

      assert has_element?(
               view,
               "[data-testid=person-agent-built-in]",
               "through their permissions"
             )

      assert has_element?(view, row("shop") <> " a[href*='/automation/hub/mcps/shop'] svg")
    end
  end

  test "a site user listed while the site keeps its users out waits, with the key form's sentence",
       ctx do
    :ok = close_to_site_users!(ctx.site.id)
    hub_mcp_person!(ctx.mcps["shop"], ctx.member, actor: ctx.site_admin)

    view = open_tab(ctx.site_admin_conn, ctx.member)

    assert keys(view) == ["shop"]
    assert has_element?(view, row("shop") <> "[data-waits=true]", "Listed, waits")

    assert view
           |> element(row("shop") <> " [data-testid=person-mcp-waits]")
           |> render()
           |> MishkaCmsCore.Test.Text.unmarked() =~ "does not let its users into Shop"
  end

  test "a master on All sites reads a person of a site, their site's MCPs", ctx do
    :ok = AdminSite.keep(ctx.master, AdminSite.all())
    view = open_tab(ctx.master_conn, ctx.staff)

    assert keys(view) == ["desk", "lobby"]
    assert has_element?(view, row("desk") <> " [data-testid=person-mcp-site]", ctx.site.name)
  end

  test "a master's own page says a master may use every MCP", ctx do
    project = create_project!(name: "Master's", actor: ctx.master, tenant: ctx.site.id)
    create_workflow!(project_id: project.id, actor: ctx.master, tenant: ctx.site.id)
    view = open_tab(ctx.master_conn, ctx.master)

    assert has_element?(view, "[data-testid=person-agent-built-in]", "A master may use every MCP")
    assert "shop" in keys(view)
  end

  test "a person added or taken off on the MCP side shows here at once, in two tabs", ctx do
    one = open_tab(ctx.site_admin_conn, ctx.member)
    two = open_tab(ctx.master_conn, ctx.member)
    assert keys(one) == []

    listed =
      read_again([one, two], fn ->
        hub_mcp_person!(ctx.mcps["shop"], ctx.member, actor: ctx.site_admin)
      end)

    for view <- [one, two], do: assert("shop" in keys(view))

    read_again([one, two], fn ->
      listed
      |> Ash.Changeset.for_destroy(:remove, %{}, actor: ctx.site_admin, tenant: ctx.site.id)
      |> Ash.destroy!()
    end)

    for view <- [one, two], do: refute("shop" in keys(view))
    assert [] = Ash.read!(HubMcpPerson, tenant: ctx.site.id, authorize?: false)
  end

  test "a key made for them elsewhere counts on its row at once", ctx do
    hub_mcp_person!(ctx.mcps["shop"], ctx.staff, actor: ctx.site_admin)
    view = open_tab(ctx.site_admin_conn, ctx.staff)
    assert has_element?(view, row("shop") <> " [data-testid=person-mcp-keys]", "0")

    read_again([view], fn ->
      hub_key!(ctx, name: "shop-key", group: "shop", user_id: ctx.staff.id)
    end)

    assert has_element?(view, row("shop") <> " [data-testid=person-mcp-keys]", "1")
  end

  test "a site user only on an MCP's list is a person, and the MCP page links to their tab",
       ctx do
    listed_only = create_user_with_permissions!([], site_id: ctx.site.id)
    hub_mcp_person!(ctx.mcps["shop"], listed_only, actor: ctx.site_admin)

    {:ok, mcp, _html} = open_hub(ctx.site_admin_conn, :mcp, ctx.mcps["shop"], tab: "people")

    assert has_element?(
             mcp,
             "[data-testid=hub-mcp-person][data-user='#{listed_only.id}'] a[data-testid=hub-mcp-person-name][href*='/people/#{listed_only.id}']"
           )

    view = open_tab(ctx.site_admin_conn, listed_only)
    assert keys(view) == ["shop"]
  end

  defp take_off(view, values \\ %{}),
    do: view |> form("[id^=hub-take-off-form] form", %{"form" => values}) |> render_submit()

  describe "Add to an MCP" do
    @picker "[id^=search-select-person-mcp-add-form][id$=-mcp_id]"

    defp search(view, text),
      do:
        render_hook(element(view, @picker), "relation_search", %{
          "filter" => "mcp_id",
          "value" => text
        })

    defp pick(view, mcp) do
      view
      |> element(@picker)
      |> render_hook("relation_select", %{
        "filter" => "mcp_id",
        "id" => mcp.id,
        "label" => mcp.name
      })
    end

    defp listed(ctx),
      do:
        HubMcpPerson
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.sort_by(& &1.mcp_id)

    test "puts them on an MCP they pick, live on its page, then Take off asks and Undo puts them back",
         ctx do
      mcp!(ctx, "helpdesk", :people)
      paused = mcp!(ctx, "paused", :people)
      Ash.Seed.update!(paused, %{paused_at: DateTime.utc_now()})

      view = open_tab(ctx.site_admin_conn, ctx.staff)

      {:ok, mcp_page, _html} =
        open_hub(ctx.site_admin_conn, :mcp, ctx.mcps["shop"], tab: "people")

      view |> element("[data-testid=person-mcp-add]") |> render_click()
      assert has_element?(view, "#person-mcp-window [data-testid=person-mcp-add-save]")
      assert view |> element("#person-mcp-window") |> render() =~ "The person"

      search(view, "s")
      assert has_element?(view, @picker, "Shop")
      refute has_element?(view, @picker, "Desk")
      refute has_element?(view, @picker, "Paused")
      search(view, "helpdesk")
      assert has_element?(view, @picker, "Helpdesk")
      refute has_element?(view, @picker, "Shop")

      pick(view, ctx.mcps["shop"])
      other = create_user_with_permissions!([], site_id: ctx.site.id)

      read_again([view, mcp_page], fn ->
        view
        |> form("[id^=person-mcp-add-form] form")
        |> render_submit(%{"form" => %{"user_id" => other.id}})
      end)

      assert [%HubMcpPerson{user_id: user_id, mcp_id: mcp_id}] = listed(ctx)
      assert {user_id, mcp_id} == {ctx.staff.id, ctx.mcps["shop"].id}
      assert has_element?(view, row("shop") <> "[data-how=listed]")
      assert has_element?(mcp_page, "[data-testid=hub-mcp-person][data-user='#{ctx.staff.id}']")
      refute has_element?(view, "#person-mcp-window [data-testid=person-mcp-add-save]")

      view |> element(row("shop") <> " [data-testid=person-mcp-off]") |> render_click()

      assert view
             |> element("#hub-take-off-window")
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.text()
             |> MishkaCmsCore.Test.Text.unmarked() =~ ~s(Take them off "Shop"?)

      refute has_element?(view, "#hub-take-off-window", "Revoke their keys on it too")
      read_again([view, mcp_page], fn -> take_off(view) end)

      assert listed(ctx) == []
      refute has_element?(view, row("shop") <> "[data-how=listed]")
      refute has_element?(mcp_page, "[data-testid=hub-mcp-person]")

      read_again([view], fn ->
        view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      end)

      assert [%HubMcpPerson{user_id: user_id}] = listed(ctx)
      assert user_id == ctx.staff.id
    end

    test "the tick revokes their keys on it, and Undo brings back the place alone", ctx do
      hub_mcp_person!(ctx.mcps["shop"], ctx.staff, actor: ctx.site_admin)
      theirs = hub_key!(ctx, group: "shop", user_id: ctx.staff.id)
      elsewhere = hub_key!(ctx, group: "read", user_id: ctx.staff.id)
      revoked? = &(Ash.reload!(&1, tenant: ctx.site.id, authorize?: false).revoked_at != nil)

      view = open_tab(ctx.site_admin_conn, ctx.staff)
      view |> element(row("shop") <> " [data-testid=person-mcp-off]") |> render_click()
      assert has_element?(view, "#hub-take-off-window", "Revoke their keys on it too")
      read_again([view], fn -> take_off(view) end)
      refute revoked?.(theirs)

      read_again([view], fn ->
        view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      end)

      view |> element(row("shop") <> " [data-testid=person-mcp-off]") |> render_click()
      read_again([view], fn -> take_off(view, %{"revoke" => "true"}) end)
      assert {listed(ctx), revoked?.(theirs), revoked?.(elsewhere)} == {[], true, false}
      assert has_element?(view, "[data-role=gervaz-toast]", "their key on it is revoked")
    end

    test "a site user taken off their only MCP stays on the page until Undo puts them back",
         ctx do
      listed_only = create_user_with_permissions!([], site_id: ctx.site.id)
      hub_mcp_person!(ctx.mcps["shop"], listed_only, actor: ctx.site_admin)
      view = open_tab(ctx.site_admin_conn, listed_only)

      view |> element(row("shop") <> " [data-testid=person-mcp-off]") |> render_click()
      read_again([view], fn -> take_off(view) end)
      assert keys(view) == []
      render_async(view)
      assert has_element?(view, "[data-testid=person-mcp-empty]")

      send(view.pid, :refresh_due)
      render_async(view)
      assert has_element?(view, "[data-testid=person-agent-mcps]")

      read_again([view], fn ->
        view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      end)

      assert keys(view) == ["shop"]
    end

    test "a master on All sites puts a site's person on its MCP", ctx do
      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      view = open_tab(ctx.master_conn, ctx.staff)

      view |> element("[data-testid=person-mcp-add]") |> render_click()
      search(view, "shop")
      pick(view, ctx.mcps["shop"])
      view |> form("[id^=person-mcp-add-form] form") |> render_submit(%{})

      assert [%HubMcpPerson{user_id: user_id}] = listed(ctx)
      assert user_id == ctx.staff.id
    end

    test "an MCP they are on already is not offered, and with none the picker says to make one",
         ctx do
      hub_mcp_person!(ctx.mcps["shop"], ctx.staff, actor: ctx.site_admin)
      view = open_tab(ctx.site_admin_conn, ctx.staff)

      view |> element("[data-testid=person-mcp-add]") |> render_click()
      search(view, "shop")
      refute has_element?(view, @picker, "Shop")
      assert MishkaCmsCore.Test.Text.unmarked(render(view)) =~ "Make one for them."
    end

    test "a master's page and a reader without the manage area show no buttons", ctx do
      project = create_project!(name: "Master's", actor: ctx.master, tenant: ctx.site.id)
      create_workflow!(project_id: project.id, actor: ctx.master, tenant: ctx.site.id)

      view = open_tab(ctx.site_admin_conn, ctx.master)
      refute has_element?(view, "[data-testid=person-mcp-buttons]")

      own = open_tab(ctx.master_conn, ctx.master)
      assert has_element?(own, "[data-testid=person-mcp-new-key]")
      refute has_element?(own, "[data-testid=person-mcp-add]")

      hub_mcp_person!(ctx.mcps["shop"], ctx.staff, actor: ctx.site_admin)

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:hub"], site_id: ctx.site.id)

      reader_conn = log_in(build_conn_for_host(), reader)

      case live(reader_conn, MishkaAutomationWeb.Routes.person_path(ctx.staff.id, @tab)) do
        {:ok, view, _html} ->
          render_async(view)
          render_async(view)
          refute has_element?(view, "[data-testid=person-mcp-buttons]")
          refute has_element?(view, "[data-testid=person-mcp-off]")

        {:error, _not_theirs} ->
          :ok
      end
    end

    test "a site admin cannot take off a row of another site by its id", ctx do
      other = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      far_admin =
        create_user_with_permissions!(["admin:dashboard:automation:hub:manage"],
          site_id: other.id
        )

      far =
        hub_mcp!(
          key: "far",
          name: "Far",
          tools: [@tool],
          access: :people,
          actor: far_admin,
          tenant: other.id
        )

      far_person = create_user_with_permissions!([], site_id: other.id)
      far_row = hub_mcp_person!(far, far_person, actor: far_admin)

      view = open_tab(ctx.site_admin_conn, ctx.staff)
      render_click(view, "part_" <> @tab, %{"do" => "off", "id" => far_row.id})

      assert [_kept] = Ash.read!(HubMcpPerson, tenant: other.id, authorize?: false)
    end
  end

  describe "New key" do
    defp key_of(ctx, name) do
      HubClient
      |> Ash.Query.filter(name == ^name)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    end

    defp make_key(view, form) do
      view
      |> form("[id^=hub-key-form] form")
      |> render_submit(%{"form" => Map.merge(%{"calls_a_minute" => "60"}, form)})

      render_async(view)
    end

    test "acts as them, offers only the MCPs they may use, shows once, and a forged person is ignored",
         ctx do
      other = create_user_with_permissions!([], site_id: ctx.site.id)
      view = open_tab(ctx.site_admin_conn, ctx.staff)

      view |> element("[data-testid=person-mcp-new-key]") |> render_click()
      assert view |> element("#hub-key-window") |> render() =~ to_string(ctx.staff.email)

      mcps = "[id^=search-select-hub-key-form][id$=-group]"

      render_hook(element(view, mcps), "relation_search", %{
        "filter" => "group",
        "value" => "desk"
      })

      assert has_element?(view, mcps, "Desk")

      render_hook(element(view, mcps), "relation_search", %{
        "filter" => "group",
        "value" => "shop"
      })

      refute has_element?(view, mcps, "Shop")

      view
      |> element(mcps)
      |> render_hook("relation_select", %{"filter" => "group", "id" => "desk", "label" => "Desk"})

      make_key(view, %{"name" => "staff-ci", "user_id" => other.id})

      assert %HubClient{user_id: user_id, group: "desk"} = key_of(ctx, "staff-ci")
      assert user_id == ctx.staff.id
      assert has_element?(view, "#hub-key-drawer [data-testid=hub-key-token]")

      view |> element("[data-testid=hub-key-done]") |> render_click()
      refute has_element?(view, "[data-testid=hub-key-token]")
    end

    test "a row's own New key fixes its MCP, and a forged MCP is ignored", ctx do
      hub_mcp_person!(ctx.mcps["shop"], ctx.staff, actor: ctx.site_admin)
      view = open_tab(ctx.site_admin_conn, ctx.staff)

      view |> element(row("shop") <> " [data-testid=person-mcp-key]") |> render_click()

      assert has_element?(view, "#hub-key-window [data-testid=hub-key-fixed-mcp][data-mcp=Shop]")

      make_key(view, %{"name" => "shop-ci", "group" => "lobby"})

      assert %HubClient{group: "shop", user_id: user_id} = key_of(ctx, "shop-ci")
      assert user_id == ctx.staff.id
    end

    test "of an MCP made of a whole extension counts its tools as its page does", ctx do
      mcp =
        hub_mcp!(
          key: "whole",
          name: "Whole",
          tools: [],
          apps: [:mishka_automation],
          access: :staff,
          actor: ctx.site_admin,
          tenant: ctx.site.id
        )

      %{tools: tools} = McpPage.reach(mcp, ctx.site_admin)
      assert tools > 1

      view = open_tab(ctx.site_admin_conn, ctx.staff)
      view |> element(row("whole") <> " [data-testid=person-mcp-key]") |> render_click()

      assert has_element?(
               view,
               "#hub-key-window [data-testid=hub-key-fixed-mcp][data-mcp=Whole]",
               "#{tools} tools"
             )
    end

    test "a site user's key is read only, and locked", ctx do
      :ok = open_to_site_users!(ctx.site.id, ["account"])
      hub_mcp_person!(ctx.mcps["shop"], ctx.member, actor: ctx.site_admin)
      view = open_tab(ctx.site_admin_conn, ctx.member)

      view |> element(row("shop") <> " [data-testid=person-mcp-key]") |> render_click()
      make_key(view, %{"name" => "member-ci", "read_only" => "false"})

      assert %HubClient{read_only: true, user_id: user_id} = key_of(ctx, "member-ci")
      assert user_id == ctx.member.id
    end

    test "a row whose list waits has no New key", ctx do
      :ok = close_to_site_users!(ctx.site.id)
      hub_mcp_person!(ctx.mcps["shop"], ctx.member, actor: ctx.site_admin)
      view = open_tab(ctx.site_admin_conn, ctx.member)

      refute has_element?(view, row("shop") <> " [data-testid=person-mcp-key]")
      assert has_element?(view, row("shop") <> " [data-testid=person-mcp-off]")
    end
  end

  describe "New MCP for them" do
    defp tick(view, tool) do
      view |> element("[data-testid=tools-pick-search]") |> render_change(%{"tools_q" => tool})
      view |> element("[data-testid=tools-pick-row][data-tool='#{tool}']") |> render_click()
    end

    test "makes an MCP of listed people with them on it; a forged open access is not taken",
         ctx do
      view = open_tab(ctx.site_admin_conn, ctx.member)

      view |> element("[data-testid=person-mcp-new-mcp]") |> render_click()
      assert has_element?(view, "#hub-mcp-window [data-testid=hub-mcp-save]")
      assert view |> element("#hub-mcp-window") |> render() =~ to_string(ctx.member.email)
      tick(view, @tool)

      read_again([view], fn ->
        view
        |> form("[id^=hub-mcp-form] form")
        |> render_submit(%{
          "form" => %{"name" => "Theirs", "key" => "theirs", "access" => "open", "why" => "x"}
        })
      end)

      mcp =
        HubMcp
        |> Ash.Query.filter(key == "theirs")
        |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
        |> Ash.load!(:people, authorize?: false)

      assert mcp.access == :people
      assert Enum.map(mcp.people, & &1.user_id) == [ctx.member.id]
      assert "theirs" in keys(view)
      refute has_element?(view, "#hub-mcp-window [data-testid=hub-mcp-save]")
    end

    test "a master on All sites makes it on the person's site", ctx do
      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      view = open_tab(ctx.master_conn, ctx.staff)

      view |> element("[data-testid=person-mcp-new-mcp]") |> render_click()
      tick(view, @tool)

      view
      |> form("[id^=hub-mcp-form] form")
      |> render_submit(%{"form" => %{"name" => "For staff", "key" => "for-staff"}})

      assert %HubMcp{access: :people, site_id: site_id} =
               HubMcp
               |> Ash.Query.filter(key == "for-staff")
               |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

      assert site_id == ctx.site.id
    end
  end

  describe "the buttons" do
    test "a plugin on hub:person_actions hides one, adds its own, and runs it for a shown person",
         ctx do
      hook = MishkaAutomation.Test.Hooks.HubPersonActions
      :persistent_term.put({hook, :test}, self())
      on_exit(fn -> :persistent_term.erase({hook, :test}) end)
      :ok = MishkaAutomation.Test.Case.plug_in("hub:person_actions", hook)

      view = open_tab(ctx.site_admin_conn, ctx.staff)

      refute has_element?(view, "[data-testid=person-mcp-new-mcp]")
      assert has_element?(view, "[data-testid=person-mcp-add]")
      assert has_element?(view, "[data-testid=person-mcp-action][data-key=guide][href$='/hub']")

      view |> element("[data-testid=person-mcp-action][data-key=audit]") |> render_click()
      staff_id = ctx.staff.id
      assert_receive {:person_action, "audit", ^staff_id}

      render_click(view, "part_" <> @tab, %{"do" => "action", "key" => "new_mcp"})
      refute has_element?(view, "#hub-mcp-window")
    end

    test "below 1180 px a row is a card: no head, the name over two of its four columns", ctx do
      view = open_tab(ctx.site_admin_conn, ctx.staff)
      assert has_element?(view, ~S([data-testid=person-mcp-row].max-\[1180px\]\:grid-cols-4))
      assert has_element?(view, ~S(.max-\[1180px\]\:col-span-2 [data-testid=person-mcp-name]))
      assert has_element?(view, ~S([data-testid=person-mcp-table] > .max-\[1180px\]\:hidden))
    end

    test "on a phone the buttons fold into one Manage access menu", ctx do
      view = open_tab(ctx.site_admin_conn, ctx.staff)

      assert view |> element("[data-testid=person-mcp-buttons]") |> render() =~
               "max-[640px]:hidden"

      assert has_element?(
               view,
               "[data-testid=person-mcp-menu] [data-testid=record-more]",
               "Manage access"
             )

      for key <- ~w(new_key new_mcp add_to_mcp),
          do: assert(has_element?(view, "[data-testid=person-mcp-menu-item][data-key=#{key}]"))

      view |> element("[data-testid=person-mcp-menu-item][data-key=add_to_mcp]") |> render_click()
      assert has_element?(view, "#person-mcp-window [data-testid=person-mcp-add-save]")
    end
  end
end
