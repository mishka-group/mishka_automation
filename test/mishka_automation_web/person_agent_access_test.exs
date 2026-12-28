# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PersonAgentAccessTest do
  @moduledoc """
  One person's "Agent access" tab (#176, #182), the MCP hub's `:tab` part of `automation.person`:
  the keys and agents that act as the person, with Revoke (a reason is needed), and their sign-ins
  at outside servers, with End the sign-in (it asks first); for a site admin of the site and a
  master, never another person's rows or another site's.
  """
  use MishkaAutomation.Test.HubPageCase

  import MishkaAutomation.ConnCase, only: [settled: 1]

  alias MishkaAutomation.{HubClient, HubServer, HubSignIn}
  alias MishkaCmsCore.Accounts.AdminSite

  @tab "automation.person.agent_access"

  setup ctx do
    server =
      Ash.Seed.seed!(HubServer, %{
        site_id: ctx.site.id,
        name: "Tracker",
        url: "https://tracker.example.com/mcp",
        auth: "oauth",
        prefix: "tracker",
        health: :healthy
      })

    sign_in =
      Ash.Seed.seed!(HubSignIn, %{
        site_id: ctx.site.id,
        server_id: server.id,
        user_id: ctx.site_admin.id,
        sealed_token: "sealed"
      })

    %{server: server, sign_in: sign_in}
  end

  # The person is read first, their panels after, then the tab's two tables.
  defp open_tab(conn, person) do
    {:ok, view, _html} = open_hub(conn, :person, person, tab: @tab)
    render_async(view)
    {:ok, view}
  end

  test "lists the person's keys and sign-ins for a site admin and a master", ctx do
    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      {:ok, view} = open_tab(conn, ctx.site_admin)

      assert has_element?(view, "[data-testid=person-tabs]", "Agent access")

      assert has_element?(
               view,
               "[data-testid=person-agent-clients] [data-testid=hub-client-name]",
               "ci-read"
             )

      assert has_element?(
               view,
               "[data-testid=person-agent-sign-ins] [data-testid=hub-sign-in-who]",
               "Tracker"
             )
    end
  end

  test "a master on All sites reads them too, with their site", ctx do
    :ok = AdminSite.keep(ctx.master, AdminSite.all())
    {:ok, view} = open_tab(ctx.master_conn, ctx.site_admin)

    assert has_element?(view, "[data-testid=hub-client-name]", "ci-read")
    assert has_element?(view, "[data-testid=hub-sign-in-who]", "Tracker")
  end

  test "another person's key and another site's are not listed", ctx do
    other =
      create_user_with_permissions!(["admin:dashboard:automation:project"], site_id: ctx.site.id)

    _theirs = hub_key!(ctx, name: "theirs", user_id: other.id)

    elsewhere = create_site!()

    :ok =
      MishkaCmsCore.Install.Extensions.mark_installed!(elsewhere.id, :mishka_automation, "0.0.1")

    _far = hub_key!(ctx, actor: ctx.master, name: "far-away", site_id: elsewhere.id)

    {:ok, view} = open_tab(ctx.site_admin_conn, ctx.site_admin)

    assert has_element?(view, "[data-testid=hub-client-name]", "ci-read")
    refute has_element?(view, "[data-testid=hub-client-name]", "theirs")
    refute has_element?(view, "[data-testid=hub-client-name]", "far-away")
  end

  test "Revoke asks why first, then ends the key", ctx do
    {:ok, view} = open_tab(ctx.site_admin_conn, ctx.site_admin)

    view |> element("[data-testid=hub-client-revoke]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})

    assert is_nil(
             Ash.get!(HubClient, ctx.key.id, tenant: ctx.site.id, authorize?: false).revoked_at
           )

    render_submit(view, "question_confirm", %{"reason" => "The laptop was lost"})
    revoked = Ash.get!(HubClient, ctx.key.id, tenant: ctx.site.id, authorize?: false)
    assert revoked.revoked_why == "The laptop was lost"

    render_async(view)
    refute has_element?(view, "[data-testid=hub-client-revoke]")
  end

  test "a buyer comes to People with their first key, which is revoked on their page", ctx do
    MishkaAutomation.Test.Hub.open_to_site_users!(ctx.site.id, ["account"])
    buyer = create_user!(site_id: ctx.site.id)
    {:ok, people, _html} = live(ctx.site_admin_conn, MishkaAutomationWeb.Routes.people_path())
    settled(people)
    row = "[data-testid=people-row][data-person='#{buyer.id}']"
    refute has_element?(people, row)

    make = fn -> hub_key!(ctx, name: "shop-agent", group: "account", user_id: buyer.id) end
    key = settled(people, make)
    assert has_element?(people, row, "No role in Automation")

    :ok = AdminSite.keep(ctx.master, ctx.site.id)

    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      {:ok, view} = open_tab(conn, buyer)
      assert has_element?(view, "[data-testid=hub-client-name]", "shop-agent")
      assert has_element?(view, "[data-testid=hub-client-revoke]")
    end

    {:ok, view} = open_tab(ctx.site_admin_conn, buyer)
    view |> element("[data-testid=hub-client-revoke]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "They asked for it"})

    assert %{revoked_why: "They asked for it"} =
             Ash.get!(HubClient, key.id, tenant: ctx.site.id, authorize?: false)

    {:ok, again} = open_tab(ctx.site_admin_conn, buyer)
    refute has_element?(again, "[data-testid=hub-client-revoke]")
  end

  test "a key's row keeps one root, a box of its id, before and after it is revoked", ctx do
    {:ok, view} = open_tab(ctx.site_admin_conn, ctx.site_admin)
    before = row_roots(view)
    assert [{"div", _id}] = before

    view |> element("[data-testid=hub-client-revoke]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "The laptop was lost"})
    render_async(view)

    assert has_element?(view, "[data-testid=hub-client-row][data-state=revoked]")
    assert row_roots(view) == before
  end

  # Each row of the keys list as its stream draws it: the root's tag and its id. The browser
  # patches a stream row by its id and tag together, so a root that changes tag stays twice.
  defp row_roots(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("[data-testid=hub-client-rows] > [id]")
    |> Enum.map(&{&1 |> LazyHTML.tag() |> hd(), &1 |> LazyHTML.attribute("id") |> hd()})
  end

  test "End the sign-in asks first, then the sign-in is gone", ctx do
    {:ok, view} = open_tab(ctx.site_admin_conn, ctx.site_admin)

    view |> element("[data-testid=hub-sign-in-end]") |> render_click()

    assert Ash.get(HubSignIn, ctx.sign_in.id, tenant: ctx.site.id, authorize?: false) |> elem(0) ==
             :ok

    render_submit(view, "question_confirm", %{})

    assert {:error, _gone} =
             Ash.get(HubSignIn, ctx.sign_in.id, tenant: ctx.site.id, authorize?: false)

    render_async(view)
    refute has_element?(view, "[data-testid=hub-sign-in-row]")
  end

  test "the tab reads none of the Overview's, Made by them's or Activity's panels; each reads when its tab opens",
       ctx do
    {:ok, view} = open_tab(ctx.site_admin_conn, ctx.site_admin)
    assert has_element?(view, "[data-testid=person-agent-clients]")

    for empty <- ~w(person-no-cards person-made-empty person-no-acts),
        do: refute(has_element?(view, "[data-testid=#{empty}]"))

    for {tab, empty} <- [
          {"made", "person-made-empty"},
          {"activity", "person-no-acts"},
          {"overview", "person-no-cards"}
        ] do
      view |> element("[data-testid=person-tabs-#{tab}]") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=#{empty}]")
    end
  end

  test "a reader without the hub's manage area has no Agent access tab", ctx do
    reader =
      create_user_with_permissions!(
        ["admin:dashboard:automation:project", "admin:dashboard:automation:workflow"],
        site_id: ctx.site.id
      )

    {:ok, view} = open_tab(log_in(build_conn_for_host(), reader), ctx.site_admin)

    refute has_element?(view, "[data-testid=person-tabs]", "Agent access")
    refute has_element?(view, "[data-testid=person-agent-access]")
  end

  describe "a tab another extension adds" do
    setup do
      :persistent_term.put({MishkaAutomation.Test.PersonTab, :test}, self())
      on_exit(fn -> :persistent_term.erase({MishkaAutomation.Test.PersonTab, :test}) end)
      :ok = plug_in("dashboard:page_parts", MishkaAutomation.Test.Hooks.PersonTabs)
    end

    test "hears what the page hears while it shows, and opens its own window", ctx do
      for key <- ["test_a.tab", "test_b.tab"] do
        {:ok, view, _html} = open_hub(ctx.site_admin_conn, :person, ctx.site_admin, tab: key)
        render_async(view)

        send(view.pid, {:form_saved, :create, {:for, key}})
        assert_receive {:person_tab_heard, ^key, {:form_saved, :create, {:for, ^key}}}

        assert has_element?(
                 view,
                 "[data-testid='person-test-tab-#{key}'] [data-testid=person-test-heard]",
                 key
               )

        view
        |> element("[data-testid='person-test-tab-#{key}'] [data-testid=person-test-open]")
        |> render_click()

        window = MishkaAutomation.Test.PersonTab.window(key)
        assert_push_event(view, "gervaz:exec-js", %{target: ^window})
      end
    end

    test "Agent access hears the page as a component too", ctx do
      {:ok, view} = open_tab(ctx.site_admin_conn, ctx.site_admin)
      send(view.pid, {:form_cancelled, Nothing})
      assert has_element?(view, "[data-testid=person-agent-clients]")
    end
  end
end
