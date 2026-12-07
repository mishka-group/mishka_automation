# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SettingsConnectionsTest do
  @moduledoc """
  The Connections part of the Settings page: the site's connections in a table, a new one saved
  through the window's form and shown at once, a row opened in the same window where its secret is
  never drawn, a removal that asks first, and on All sites a sentence that asks for one site.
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

    assert has_element?(view, "[data-testid=settings-connections]")
    assert has_element?(view, "[data-testid=settings-menu-connections-count]", "0")
    assert has_element?(view, "[data-testid=settings-connections-note]")

    view |> element("[data-testid=settings-connections-new]") |> render_click()
    view |> form("#connection-window form") |> render_change(typed("Warehouse API"))
    view |> form("#connection-window form") |> render_submit(typed("Warehouse API"))

    html = settled(view)
    assert html =~ "&quot;Warehouse API&quot; was saved."
    assert html =~ "Needs a look"
    refute html =~ @secret

    assert [connection] = MishkaAutomation.list_connections!(ctx.opts)
    assert to_string(connection.name) == "Warehouse API"
    assert has_element?(view, "[data-testid=connection-#{connection.id}]", "Warehouse API")
    assert has_element?(view, "[data-testid=connection-health-#{connection.id}]", "Healthy")

    send(view.pid, {:row_action, "open_connection", %{"id" => connection.id}})
    html = settled(view)
    assert html =~ "Change the connection"
    refute html =~ @secret

    view
    |> form("#connection-window form")
    |> render_submit(%{"form" => %{"description" => "Reads the stock, twice", "secret" => ""}})

    assert settled(view) =~ "&quot;Warehouse API&quot; was saved."
    kept = MishkaAutomation.get_connection!(connection.id, ctx.opts)
    assert kept.description == "Reads the stock, twice"
    assert kept.sealed_secret == connection.sealed_secret
  end

  test "a short secret is refused under its field and nothing is saved", ctx do
    {:ok, view, _html} = live(ctx.site_conn, @path)
    view |> element("[data-testid=settings-connections-new]") |> render_click()

    params = put_in(typed("Short")["form"]["secret"], "short")
    html = view |> form("#connection-window form") |> render_submit(params)

    assert html =~ "This looks too short for a secret."
    assert MishkaAutomation.list_connections!(ctx.opts) == []
  end

  test "Remove asks first, then the connection is gone", ctx do
    connection =
      MishkaAutomation.create_connection!(
        %{
          name: "Help desk",
          kind: "webhook_secret",
          secret: @secret
        },
        ctx.opts
      )

    {:ok, view, _html} = live(ctx.site_conn, @path)
    send(view.pid, {:row_action, "open_connection", %{"id" => connection.id}})
    settled(view)

    view |> element("[data-testid=connection-remove]") |> render_click()
    assert settled(view) =~ "Remove this connection?"
    render_submit(view, "question_confirm", %{})

    assert settled(view) =~ "&quot;Help desk&quot; was removed."
    assert MishkaAutomation.list_connections!(ctx.opts) == []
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

  test "on All sites a master is asked to choose one site", ctx do
    {:ok, view, _html} = live(ctx.conn, @path)

    assert has_element?(view, "[data-testid=settings-connections]", "Choose one site")
    refute has_element?(view, "[data-testid=settings-connections-new]")
  end
end
