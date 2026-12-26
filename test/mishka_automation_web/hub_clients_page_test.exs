# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubClientsPageTest do
  @moduledoc """
  The hub's Clients card and its Clients page: the card's tabs Connected now and All each show at
  most four clients (All: the ones that still work first, then the most recently used), with one
  link to the page on the same filter and the count of every client the reader may see; the page lists them all, a page at a time, with the chips
  (All, Connected now, Active, Revoked, each counted) and a search by name or person, kept to the
  reader's site, and each row opens One client.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.HubClient
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  defp names(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=hub-client-name]")
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))
  end

  defp ago(seconds), do: DateTime.add(DateTime.utc_now(), -seconds, :second)

  defp used!(client, seconds_ago),
    do: Ash.Seed.update!(client, %{last_used_at: ago(seconds_ago)})

  defp revoke!(client, actor, site_id) do
    client
    |> Ash.Changeset.for_update(:revoke, %{why: "no longer needed"},
      actor: actor,
      tenant: site_id
    )
    |> Ash.update!()
  end

  defp card_link(view), do: element(view, "[data-testid=hub-clients-all]")

  describe "the card on the hub" do
    test "All shows eight clients at most, the most recently used first, and one link with every client counted",
         ctx do
      keys = for n <- 1..9, do: hub_key!(ctx, name: "extra-#{n}")
      used!(Enum.at(keys, 4), 30)
      used!(Enum.at(keys, 0), 7200)
      used!(Enum.at(keys, 2), 3600)

      for conn <- [ctx.master_conn, ctx.site_admin_conn] do
        {:ok, view, _html} = open_hub(conn, :hub, nil, clients: "all")

        assert [first, second, third | rest] = names(view)
        assert [_, _, _, _, _] = rest
        assert first == "extra-5"
        assert second == "extra-3"
        assert third == "extra-1"
        assert has_element?(view, "[data-testid=hub-clients-all]", words("See all 10 clients"))
        assert render(card_link(view)) =~ Routes.hub_clients_path()
        refute has_element?(view, "[data-testid=hub-client-rows] + * button", "Show more")
      end
    end

    test "keeps its heading and help line, with the Connected now and All tabs", ctx do
      {:ok, view, html} = open_hub(ctx.site_admin_conn)

      assert has_element?(view, "[data-testid=hub-clients]", "Clients")
      assert html =~ "Each client acts as a person"
      assert has_element?(view, "[data-testid=hub-clients-view-connected][aria-pressed=true]")
      assert has_element?(view, "[data-testid=hub-clients-view-all]")
    end

    test "says the count in the singular for one client", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :hub, nil, clients: "all")

      assert names(view) == ["ci-read"]
      assert has_element?(view, "[data-testid=hub-clients-all]", words("See the 1 client"))
    end

    test "a site with no client keeps its empty state and draws no link", ctx do
      other = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      :ok = AdminSite.keep(ctx.master, other.id)
      {:ok, view, _html} = open_hub(ctx.master_conn, :hub, nil, clients: "all")

      assert has_element?(view, "[data-testid=hub-client-empty]", "No client yet")
      refute has_element?(view, "[data-testid=hub-clients-all]")
    end

    test "a key made while the page is open takes its place at the top of eight", ctx do
      for n <- 1..8, do: hub_key!(ctx, name: "older-#{n}")
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :hub, nil, clients: "all")
      assert length(names(view)) == 8

      settled(view, fn ->
        ctx |> hub_key!(name: "brand-new") |> used!(1)
      end)

      assert length(names(view)) == 8
      assert hd(names(view)) == "brand-new"
      assert has_element?(view, "[data-testid=hub-clients-all]", words("See all 10 clients"))
      assert render(card_link(view)) =~ "mt-auto"
    end
  end

  describe "the card's read" do
    test "gives four clients in a few queries, however many the site has", ctx do
      read = fn ->
        HubClient
        |> Ash.Query.for_read(:hub_list, %{first: 4}, actor: ctx.site_admin, tenant: ctx.site.id)
        |> Ash.read!()
      end

      for n <- 1..4, do: hub_key!(ctx, name: "few-#{n}")
      {rows, few} = queries(read)
      assert [_, _, _, _] = rows

      for n <- 1..6, do: hub_key!(ctx, name: "many-#{n}")
      {rows, many} = queries(read)
      assert [_, _, _, _] = rows
      assert length(many) == length(few)
      assert Enum.count_until(many, 5) <= 4, "more than 4 queries: #{inspect(many)}"
    end
  end

  describe "the Clients page" do
    test "lists every client, revoked ones too, as a master and as a site admin", ctx do
      gone = hub_key!(ctx, name: "gone-key")
      revoke!(gone, ctx.site_admin, ctx.site.id)

      for n <- 1..5, do: hub_key!(ctx, name: "bulk-#{n}")

      for conn <- [ctx.master_conn, ctx.site_admin_conn] do
        {:ok, view, _html} = open_hub(conn, :clients)

        listed = names(view)
        assert length(listed) == 7
        assert "ci-read" in listed
        assert "gone-key" in listed
        assert has_element?(view, "[data-testid=hub-client-row][data-state=revoked]", "gone-key")
        assert has_element?(view, "[data-testid=hub-client-group]")
        assert has_element?(view, "[data-testid=hub-client-calls]", "0 calls today")
      end
    end

    test "each client names the MCP it is on as an MCP, so a made MCP's key never reads as a client",
         ctx do
      MishkaAutomation.Test.Hub.hub_mcp!(
        key: "qa-shop",
        tools: ["workflows.read"],
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )

      hub_key!(ctx, name: "shop-desk-key", group: "qa-shop")
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :clients)

      refute "qa-shop" in names(view)

      chip =
        view
        |> element("[data-testid=hub-client-group][data-mcp=qa-shop]")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.text()
        |> unmarked()

      assert chip =~ ~r/MCP\s*qa-shop/
      assert has_element?(view, "[data-testid=hub-client-group][data-mcp=read]")
    end

    test "says where it is, with a way back to the MCP hub", ctx do
      {:ok, view, html} = open_hub(ctx.site_admin_conn, :clients)

      assert html =~ "MCP hub"
      assert has_element?(view, "[data-testid=page-crumbs] a[href='#{Routes.hub_path()}']")
      assert has_element?(view, "[data-testid=automation-hub-clients-page]")
    end

    test "the card, the page's All chip and its rows count the same clients, read after read",
         ctx do
      helper =
        create_user_with_permissions!(["admin:dashboard:automation:hub:keys"],
          site_id: ctx.site.id
        )

      hub_key!(ctx, name: "helper-own", actor: helper, user_id: helper.id)
      hub_key!(ctx, name: "made-for-helper", user_id: helper.id)
      gone = hub_key!(ctx, name: "gone-key")
      revoke!(gone, ctx.site_admin, ctx.site.id)
      ended = hub_key!(ctx, name: "ended-key")
      Ash.Seed.update!(ended, %{ends_at: ago(60)})
      other = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      far =
        create_user_with_permissions!(["admin:dashboard:automation:hub:keys"], site_id: other.id)

      hub_key!(%{site: other, site_admin: far}, name: "far-key")

      :ok = AdminSite.keep(ctx.master, ctx.site.id)

      for conn <- [ctx.master_conn, ctx.site_admin_conn] do
        {:ok, hub, _html} = open_hub(conn, :hub, nil, clients: "all")
        render_async(hub)
        assert has_element?(hub, "[data-testid=hub-clients-all]", words("See all 5 clients"))

        {:ok, again, _html} = open_hub(conn, :hub, nil, clients: "all")
        render_async(again)
        assert has_element?(again, "[data-testid=hub-clients-all]", words("See all 5 clients"))

        {:ok, page, _html} = open_hub(conn, :clients)
        assert has_element?(page, "[data-testid=hub-clients-state-all]", "5")
        assert length(names(page)) == 5
        {:ok, page, _html} = open_hub(conn, :clients)
        assert has_element?(page, "[data-testid=hub-clients-state-all]", "5")
        assert length(names(page)) == 5
      end
    end

    test "counts its chips: All, Connected now, Active and Revoked", ctx do
      used!(ctx.key, 20)
      gone = hub_key!(ctx, name: "gone-key")
      revoke!(gone, ctx.site_admin, ctx.site.id)
      hub_key!(ctx, name: "quiet-key")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :clients)

      assert has_element?(view, "[data-testid=hub-clients-state-all]", "3")
      assert has_element?(view, "[data-testid=hub-clients-state-connected]", "1")
      assert has_element?(view, "[data-testid=hub-clients-state-active]", "2")
      assert has_element?(view, "[data-testid=hub-clients-state-revoked]", "1")
    end

    test "a chip keeps the list to its clients and writes itself into the address", ctx do
      used!(ctx.key, 20)
      gone = hub_key!(ctx, name: "gone-key")
      revoke!(gone, ctx.site_admin, ctx.site.id)
      hub_key!(ctx, name: "quiet-key")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :clients)

      view |> element("[data-testid=hub-clients-state-connected]") |> render_click()
      assert_patch(view, Routes.hub_clients_path(state: "connected"))
      render_async(view)
      render_async(view)
      assert names(view) == ["ci-read"]

      view |> element("[data-testid=hub-clients-state-revoked]") |> render_click()
      assert_patch(view, Routes.hub_clients_path(state: "revoked"))
      render_async(view)
      render_async(view)
      assert names(view) == ["gone-key"]

      view |> element("[data-testid=hub-clients-state-active]") |> render_click()
      render_async(view)
      render_async(view)
      assert Enum.sort(names(view)) == ["ci-read", "quiet-key"]

      view |> element("[data-testid=hub-clients-state-all]") |> render_click()
      assert_patch(view, Routes.hub_clients_path())
      render_async(view)
      render_async(view)
      assert length(names(view)) == 3
    end

    test "an address with a chip opens on it", ctx do
      gone = hub_key!(ctx, name: "gone-key")
      revoke!(gone, ctx.site_admin, ctx.site.id)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :clients, nil, state: "revoked")

      assert names(view) == ["gone-key"]
      assert has_element?(view, "[data-testid=hub-clients-state-revoked][aria-pressed=true]")
    end

    test "searches by the client's name and by the person it acts as", ctx do
      lena =
        create_user_with_permissions!(["admin:dashboard:automation:project"],
          site_id: ctx.site.id
        )

      Ash.Seed.update!(lena, %{name: "Lena Fischer"})
      hub_key!(ctx, name: "nightly-report", user_id: lena.id)
      hub_key!(ctx, name: "weekly-digest")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :clients)
      assert length(names(view)) == 3

      view
      |> form("#hub-clients-filters-form", %{"q" => "nightly"})
      |> render_change()

      assert_patch(view, Routes.hub_clients_path(q: "nightly"))
      render_async(view)
      render_async(view)
      assert names(view) == ["nightly-report"]

      view |> form("#hub-clients-filters-form", %{"q" => "fischer"}) |> render_change()
      render_async(view)
      render_async(view)
      assert names(view) == ["nightly-report"]

      view |> form("#hub-clients-filters-form", %{"q" => "nothing-like-it"}) |> render_change()
      render_async(view)
      render_async(view)
      assert names(view) == []
      assert has_element?(view, "[data-testid=hub-client-empty]", "No client matches")
    end

    test "the chips count under the search", ctx do
      hub_key!(ctx, name: "nightly-report")
      gone = hub_key!(ctx, name: "nightly-old")
      revoke!(gone, ctx.site_admin, ctx.site.id)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :clients, nil, q: "nightly")

      assert has_element?(view, "[data-testid=hub-clients-state-all]", "2")
      assert has_element?(view, "[data-testid=hub-clients-state-revoked]", "1")
    end

    test "a row opens the client's own page", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :clients)

      assert {:error, {:live_redirect, %{to: to}}} =
               view |> element("[data-testid=hub-client-row]", "ci-read") |> render_click()

      assert to == Routes.hub_client_path(ctx.key.id)
    end

    test "keeps to the site: another site's key is listed for no site admin, with its site for a master",
         ctx do
      other = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      hub_key!(ctx, actor: ctx.master, name: "elsewhere", site_id: other.id)

      {:ok, admin_view, _html} = open_hub(ctx.site_admin_conn, :clients)
      assert names(admin_view) == ["ci-read"]
      refute has_element?(admin_view, "[data-testid=hub-client-site]")

      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, master_view, _html} = open_hub(ctx.master_conn, :clients)

      assert "ci-read" in names(master_view)
      assert "elsewhere" in names(master_view)
      assert has_element?(master_view, "[data-testid=hub-client-site]")
      assert has_element?(master_view, "[data-testid=hub-clients-state-all]", "2")
    end

    test "a person who holds only the keys area sees only their own keys", ctx do
      maker =
        create_user_with_permissions!(["admin:dashboard:automation:hub:keys"],
          site_id: ctx.site.id
        )

      hub_key!(ctx, actor: maker, name: "mine")

      {:ok, view, _html} = open_hub(log_in(build_conn_for_host(), maker), :clients)

      assert names(view) == ["mine"]
      assert has_element?(view, "[data-testid=hub-clients-state-all]", "1")
    end

    test "without the hub's area the page is refused", ctx do
      outsider =
        create_user_with_permissions!(["admin:dashboard:automation:project"],
          site_id: ctx.site.id
        )

      assert {:error, {_kind, _to}} =
               live(log_in(build_conn_for_host(), outsider), Routes.hub_clients_path())
    end

    test "a key made while the page is open slides in", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :clients)
      assert names(view) == ["ci-read"]

      settled(view, fn -> hub_key!(ctx, name: "arrived-live") end)

      assert "arrived-live" in names(view)
      assert has_element?(view, "[data-testid=hub-clients-state-all]", "2")
    end

    test "reads its rows a page at a time", ctx do
      for n <- 1..25, do: hub_key!(ctx, name: "many-#{String.pad_leading("#{n}", 2, "0")}")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :clients)

      assert length(names(view)) == 20
      assert has_element?(view, "[data-testid=hub-clients-state-all]", "26")

      view
      |> element("[data-testid=hub-client-table] button", "Show more clients")
      |> render_click()

      render_async(view)
      render_async(view)
      assert length(names(view)) == 26
    end
  end

  test "an address value of the wrong shape is read as not given, on each page of a client",
       ctx do
    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      for wrong <- ["q[a]=b", "state[]=revoked", "q[a]=b&state[a][b]=c"] do
        {:ok, view, _html} = live(conn, Routes.hub_clients_path() <> "?" <> wrong)
        render_async(view)
        assert names(view) == [ctx.key.name]
      end

      {:ok, view, _html} = live(conn, Routes.hub_clients_path() <> "?q[a]=b&state=revoked")
      render_async(view)
      assert names(view) == []

      for page <- [
            Routes.hub_client_path(ctx.key.id),
            Routes.hub_mcp_path("read"),
            Routes.hub_path()
          ] do
        {:ok, view, _html} =
          live(conn, page <> "?tab[a]=b&site[a]=b&clients[a]=b&servers[]=in&try[a]=b&add[a]=b")

        assert render_async(view) =~ "automation-hub"
      end
    end
  end
end
