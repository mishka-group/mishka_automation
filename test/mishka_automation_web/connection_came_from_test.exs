# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ConnectionCameFromTest do
  @moduledoc """
  A connection's page opened from something that uses more than one connection
  (`?from=workflow:<id>`, `?from=provider:<id>`) says so under its head, with a switch between
  them: a press shows the other one on the same tab, the address keeping where the reader came
  from. Nothing shows without `from`, for a `from` that names one connection or one the page's
  connection is not in, or for a workflow of another site. A provider with a second key links
  its keys with its `from`; a master on All sites gets the same switch.
  """
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Routes

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    [warehouse, shop] = connections!(opts)

    %{
      admin: admin,
      site_conn: log_in(build_conn_for_host(), admin),
      opts: opts,
      warehouse: warehouse,
      shop: shop
    }
  end

  defp connections!(opts) do
    for name <- ["Warehouse API", "Shop API"] do
      MishkaAutomation.create_connection!(
        %{
          name: name,
          kind: "api_key",
          base_url: "https://93.184.215.14",
          secret: "wh-9f3c-secret"
        },
        opts
      )
    end
  end

  defp workflow!(opts, connections) do
    project = create_project!(opts)

    steps =
      for {name, at} <- Enum.with_index(connections) do
        %{
          "id" => "call#{at}",
          "group" => "main",
          "type" => "http",
          "name" => "Call #{at}",
          "settings" => %{"connection" => name, "url" => "/stock"}
        }
      end

    draft = %{
      "meta" => %{"name" => "Stock"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => steps
    }

    published_workflow!(%{project_id: project.id, draft: draft}, opts)
  end

  defp picks(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("[data-testid=connection-came-from-pick] button")
    |> Enum.map(&{String.trim(LazyHTML.text(&1)), LazyHTML.attribute(&1, "aria-pressed")})
  end

  test "from a workflow with two connections it switches between them on the same tab", ctx do
    workflow = workflow!(ctx.opts, ["warehouse api", "Shop API"])
    from = "workflow:" <> workflow.id

    {:ok, view, _html} =
      live(ctx.site_conn, Routes.connection_path(ctx.warehouse, tab: "used", from: from))

    assert has_element?(
             view,
             "[data-testid=connection-came-from]",
             words("You came from something that uses 2 connections:")
           )

    assert picks(view) == [{"Shop API", ["false"]}, {"Warehouse API", ["true"]}]

    view |> element("[data-testid=connection-came-from-pick-shop-api]") |> render_click()

    assert_patch(view, Routes.connection_path(ctx.shop, tab: "used", from: from))
    assert has_element?(view, "[data-testid=connection-page] h1", words("Shop API"))
    assert picks(view) == [{"Shop API", ["true"]}, {"Warehouse API", ["false"]}]
    assert has_element?(view, "[data-testid=connection-used-row]", words("Stock"))

    assert view
           |> render()
           |> LazyHTML.from_document()
           |> LazyHTML.query("[data-testid=connection-page] [role=tablist] a")
           |> LazyHTML.attribute("href")
           |> Enum.all?(&String.contains?(&1, URI.encode_query(from: from)))
  end

  test "no switch without from, for one connection, an unknown from or another site's workflow",
       ctx do
    one = workflow!(ctx.opts, ["Warehouse API"])
    other_site = create_site!()

    other_admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other_site.id)

    other_opts = [actor: other_admin, tenant: other_site.id]
    connections!(other_opts)
    elsewhere = workflow!(other_opts, ["Warehouse API", "Shop API"])

    for from <- [
          nil,
          "workflow:" <> one.id,
          "workflow:not-an-id",
          "elsewhere:" <> one.id,
          "workflow:" <> elsewhere.id
        ] do
      {:ok, view, _html} = live(ctx.site_conn, Routes.connection_path(ctx.warehouse, from: from))
      refute has_element?(view, "[data-testid=connection-came-from]"), inspect(from)
    end
  end

  test "a provider with a second key links its keys with where they came from", ctx do
    provider =
      MishkaAutomation.create_model_provider!(%{kind: "anthropic"}, ctx.opts)

    keys =
      for {name, order} <- [{"Anthropic key", 0}, {"Anthropic key 2", 1}] do
        key =
          MishkaAutomation.create_connection!(
            %{
              name: name,
              kind: "api_key",
              base_url: "https://93.184.215.14",
              secret: "an-9f3c-secret"
            },
            ctx.opts
          )

        MishkaAutomation.add_model_provider_key!(
          %{provider_id: provider.id, connection_id: key.id, order: order},
          ctx.opts
        )

        key
      end

    {:ok, view, _html} = live(ctx.site_conn, Routes.provider_path("anthropic", "keys"))

    hrefs =
      view
      |> render()
      |> LazyHTML.from_document()
      |> LazyHTML.query("[data-testid=provider-key-row]")
      |> LazyHTML.attribute("href")

    assert hrefs ==
             Enum.map(keys, &Routes.connection_path(&1, site: true, from: "provider:anthropic"))

    {:ok, view, _html} = live(ctx.site_conn, hd(hrefs))
    assert picks(view) == [{"Anthropic key", ["true"]}, {"Anthropic key 2", ["false"]}]
  end

  test "a master on All sites gets the same switch, in the connection's site", ctx do
    workflow = workflow!(ctx.opts, ["Warehouse API", "Shop API"])
    from = "workflow:" <> workflow.id

    {:ok, view, _html} =
      live(ctx.conn, Routes.connection_path(ctx.warehouse, site: true, from: from))

    assert picks(view) == [{"Shop API", ["false"]}, {"Warehouse API", ["true"]}]
    view |> element("[data-testid=connection-came-from-pick-shop-api]") |> render_click()
    assert_patch(view, Routes.connection_path(ctx.shop, site: true, from: from))
  end
end
