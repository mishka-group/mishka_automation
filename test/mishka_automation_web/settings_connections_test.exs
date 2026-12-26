# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SettingsConnectionsTest do
  @moduledoc """
  The Connections part of the Settings page: the site's connections in a table, a new one saved
  through the window's form and shown at once with its secret never drawn, a row that opens the
  connection's own page, the search and the Needs a look / Paused segments, and on All sites every
  site's connections with a Site field in the form. The page of one connection is
  `MishkaAutomationWeb.SettingsRecordPagesTest`.
  """
  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  @path "/admin/dashboard/automation/settings?section=connections"
  @secret "wh-7d1e-secret-for-the-page"

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    conn = log_in(build_conn_for_host(), admin)
    %{admin: admin, site_conn: conn, opts: [actor: admin, tenant: site.id]}
  end

  # What the page hears for its part reaches it in a later message (`send_update/3`), and a toast
  # the part says in one more: each render waits for the messages sent before it.
  defp settled(view) do
    render(view)
    render(view)
    render(view)
  end

  # A broadcast reaches the table through the page's forwarder, and the table reads the rows it
  # names in a burst of its own: each render waits for the messages sent before it.
  defp settle(view) do
    render(view)
    render(view)
    render_async(view)
  end

  defp typed(name),
    do: %{
      "form" => %{
        "name" => name,
        "description" => "Reads the stock",
        "kind" => "api_key",
        "options" => %{"header" => "X-Api-Key"},
        "base_url" => "https://api.shipping.example",
        "secret" => @secret,
        "ends_in" => "never"
      }
    }

  test "a new connection is saved, sealed, and its secret is never drawn", ctx do
    {:ok, view, _html} = live(ctx.site_conn, @path)
    render_async(view)

    assert has_element?(view, "[data-testid=settings-connections]")
    assert has_element?(view, "[data-testid=settings-menu-connections-count]", words("0"))
    assert has_element?(view, "[data-testid=settings-connections-note]")

    view |> element("[data-testid=settings-connections-new]") |> render_click()
    view |> form("#connection-window form") |> render_change(typed("Warehouse API"))
    view |> form("#connection-window form") |> render_submit(typed("Warehouse API"))

    html = settled(view)
    assert unmarked(html) =~ "&quot;Warehouse API&quot; was saved."
    assert unmarked(html) =~ "Needs a look"
    refute unmarked(html) =~ @secret

    assert [connection] = MishkaAutomation.list_connections!(ctx.opts)
    assert unmarked(to_string(connection.name)) == "Warehouse API"
    assert has_element?(view, "[data-testid=connection-#{connection.id}]", words("Warehouse API"))

    assert has_element?(
             view,
             "[data-testid=connection-health-#{connection.id}]",
             words("Not tested yet")
           )

    assert has_element?(
             view,
             ~s([data-testid=connection-#{connection.id}][href="/admin/dashboard/automation/settings/connections/warehouse-api"])
           )
  end

  test "the form's Who may use it tab keeps the projects, the limit and the switches", ctx do
    shop = create_project!(%{name: "Shop"}, ctx.opts)
    {:ok, view, _html} = live(ctx.site_conn, @path)
    view |> element("[data-testid=settings-connections-new]") |> render_click()

    assert render(view) =~ "Who may use it"

    params =
      update_in(typed("Warehouse API")["form"], fn form ->
        Map.merge(form, %{
          "who" => "projects",
          "project_ids" => [shop.id],
          "unattended" => "false",
          "calls_per_minute" => "30",
          "test_after_save" => "false"
        })
      end)

    view |> form("#connection-window form") |> render_change(params)
    view |> form("#connection-window form") |> render_submit(params)
    settled(view)

    assert [connection] = MishkaAutomation.list_connections!(ctx.opts)

    assert %{who: :projects, unattended: false, calls_per_minute: 30} = connection
    assert connection.project_ids == [shop.id]
    assert connection.owner_id == ctx.admin.id
  end

  test "a short secret is refused under its field and nothing is saved", ctx do
    {:ok, view, _html} = live(ctx.site_conn, @path)
    view |> element("[data-testid=settings-connections-new]") |> render_click()

    params = put_in(typed("Short")["form"]["secret"], "short")
    html = view |> form("#connection-window form") |> render_submit(params)

    assert html =~ "This looks too short for a secret."
    assert MishkaAutomation.list_connections!(ctx.opts) == []
  end

  test "the search and the segments narrow the rows, and an emptied list offers to clear them",
       ctx do
    help =
      MishkaAutomation.create_connection!(
        %{name: "Help desk", kind: "webhook_secret", secret: @secret},
        ctx.opts
      )

    billing =
      MishkaAutomation.create_connection!(
        %{name: "Billing API", kind: "webhook_secret", secret: @secret},
        ctx.opts
      )

    MishkaAutomation.update_connection!(billing, %{paused: true}, ctx.opts)

    {:ok, view, _html} = live(ctx.site_conn, @path)
    render_async(view)
    assert has_element?(view, "[data-testid=connection-#{help.id}]")
    assert has_element?(view, "[data-testid=connection-#{billing.id}]")

    view |> form("#connections-table-filter") |> render_change(%{"q" => "help", "look" => "all"})
    render_async(view)
    assert has_element?(view, "[data-testid=connection-#{help.id}]")
    refute has_element?(view, "[data-testid=connection-#{billing.id}]")

    view |> form("#connections-table-filter") |> render_change(%{"q" => "", "look" => "paused"})
    render_async(view)
    refute has_element?(view, "[data-testid=connection-#{help.id}]")
    assert has_element?(view, "[data-testid=connection-health-#{billing.id}]", "Paused")

    view |> form("#connections-table-filter") |> render_change(%{"q" => "", "look" => "look"})
    render_async(view)
    assert has_element?(view, "[data-testid=connections-empty]", "No connection matches")

    view |> element("[data-testid=connections-clear]") |> render_click()
    render_async(view)
    assert has_element?(view, "[data-testid=connection-#{help.id}]")
    assert has_element?(view, "[data-testid=connection-#{billing.id}]")
  end

  test "a row says what its connection is for, whatever way it signs in", ctx do
    :ok =
      plug_in(
        MishkaAutomation.Settings.Channels.event(),
        MishkaAutomation.Test.Hooks.Channels,
        %{extension: :test_chat}
      )

    made =
      for {name, kind} <- [
            {"Anthropic key", "api_key"},
            {"Test chat bot", "bearer"},
            {"Test repo app", "bearer"},
            {"Help desk", "webhook_secret"},
            {"Warehouse API", "api_key"}
          ],
          do:
            MishkaAutomation.create_connection!(
              %{
                name: name,
                kind: kind,
                secret: @secret,
                options: %{"header" => "X-Api-Key"},
                base_url: "https://a.example"
              },
              ctx.opts
            )

    provider = MishkaAutomation.create_model_provider!(%{kind: "anthropic"}, ctx.opts)

    MishkaAutomation.add_model_provider_key!(
      %{provider_id: provider.id, connection_id: hd(made).id},
      ctx.opts
    )

    {:ok, view, _html} = live(ctx.site_conn, @path)
    render_async(view)

    said =
      for connection <- made,
          label <- ["Model provider", "Chat channel", "OAuth app", "Webhook secret", "HTTP key"],
          has_element?(
            view,
            "[data-testid=connection-row]:has([data-testid=connection-#{connection.id}]) [data-testid=connection-service]",
            label
          ),
          do: label

    assert said ==
             ["Model provider", "Chat channel", "OAuth app", "Webhook secret", "HTTP key"]

    [first | _rest] = made

    row =
      view
      |> element("[data-testid=connection-row]:has([data-testid=connection-#{first.id}])")
      |> render()

    assert row =~ MishkaAutomationWeb.Components.card_mode(:row)

    for label <- ["Kind", "Used by", "Secret", "Last used", "Health"],
        do: assert(row =~ label)

    assert has_element?(
             view,
             "a[href='#{MishkaAutomationWeb.Routes.connection_path(first)}'][data-testid=connection-#{first.id}]"
           )
  end

  test "a connection saved, renamed or removed elsewhere reaches the open table without a reload",
       ctx do
    {:ok, view, _html} = live(ctx.site_conn, @path)
    render_async(view)
    refute render(view) =~ "Help desk"

    connection =
      MishkaAutomation.create_connection!(
        %{name: "Help desk", kind: "webhook_secret", secret: @secret},
        ctx.opts
      )

    assert settle(view) =~ "Help desk"

    renamed = MishkaAutomation.update_connection!(connection, %{name: "Support desk"}, ctx.opts)
    html = settle(view)
    assert html =~ "Support desk"
    refute html =~ "Help desk"

    MishkaAutomation.destroy_connection!(renamed, ctx.opts)
    refute settle(view) =~ "Support desk"
  end

  describe "a master on All sites" do
    setup %{site: site} do
      shop = create_site!(name: "shop", host: "shop.localhost", active: true)
      cache_site(shop)
      keeper = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: shop.id)

      MishkaAutomation.create_connection!(Map.put(fields("Home API"), :secret, @secret),
        actor: create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id),
        tenant: site.id
      )

      MishkaAutomation.create_connection!(Map.put(fields("Shop API"), :secret, @secret),
        actor: keeper,
        tenant: shop.id
      )

      %{shop: shop, shop_opts: [actor: keeper, tenant: shop.id]}
    end

    defp fields(name),
      do: %{
        name: name,
        kind: "api_key",
        options: %{"header" => "X-Api-Key"},
        base_url: "https://a.example"
      }

    test "sees every site's connections, each with its site", ctx do
      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)

      assert has_element?(view, "[data-testid=settings-connections]", "Home API")
      assert has_element?(view, "[data-testid=settings-connections]", "Shop API")
      assert has_element?(view, "[data-testid=connection-site]", "shop")
      assert has_element?(view, ~s(a[href$="/connections/shop-api?site=#{ctx.shop.id}"]))
    end

    # A browser alone measures it: this keeps the two facts the fit hangs on, a table whose columns
    # follow its own width, and the health never among what a narrow one leaves out.
    test "reads a table that leaves out the secret, then the last use, before it cuts the health",
         ctx do
      for conn <- [ctx.conn, ctx.site_conn] do
        {:ok, view, _html} = live(conn, @path)
        render_async(view)
        assert has_element?(view, "[data-testid=connections-table].\\@container")
        refute has_element?(view, "[data-testid=connection-row][style]")

        {_row, _attrs, cells} =
          view
          |> element("[data-testid=connection-row]:has([href*='home-api'])")
          |> render()
          |> LazyHTML.from_fragment()
          |> LazyHTML.to_tree()
          |> hd()

        left_out =
          for {"span", attrs, _inside} <- cells, do: attrs |> Map.new() |> Map.get("class", "")

        assert [false, false, false, true, true, false] ==
                 Enum.map(left_out, &(&1 =~ ~r/@max-\[\d+px\]:hidden/))
      end
    end

    test "makes a connection on the site picked in the form's Site field", ctx do
      {:ok, view, _html} = live(ctx.conn, @path)
      view |> element("[data-testid=settings-connections-new]") |> render_click()
      assert has_element?(view, "#connection-window [role=combobox][phx-value-filter=site_id]")

      view
      |> element("#connection-window [id^=search-select-connection-form][id$=-site_id]")
      |> render_hook("relation_select", %{
        "filter" => "site_id",
        "id" => ctx.shop.id,
        "label" => ctx.shop.name
      })

      view |> form("#connection-window form") |> render_submit(typed("Courier API"))
      assert unmarked(settled(view)) =~ "&quot;Courier API&quot; was saved."

      names =
        ctx.shop_opts |> MishkaAutomation.list_connections!() |> Enum.map(&to_string(&1.name))

      assert "Courier API" in names

      refute "Courier API" in Enum.map(
               MishkaAutomation.list_connections!(ctx.opts),
               &to_string(&1.name)
             )
    end
  end
end
