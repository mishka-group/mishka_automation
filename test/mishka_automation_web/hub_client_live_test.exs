# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubClientLiveTest do
  @moduledoc """
  One client's live side: its status from its last call (Active now, Last call … ago, Never
  called), a new call that turns it active and counts at once, its ten newest calls on Overview,
  whom it acts as linked to People for a reader who may open it, and its Calls tab a page at a
  time.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.HubCall
  alias MishkaAutomation.Test.Hub
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Test.Factory

  @settled [:mishka_cms, :live_page, :settled]

  defp call!(ctx, client, seconds_ago, tool \\ "hub_test:project:read") do
    Ash.Seed.seed!(HubCall, %{
      site_id: ctx.site.id,
      client_id: client.id,
      user_id: client.user_id,
      group: client.group,
      tool: tool,
      outcome: :ok,
      inserted_at: DateTime.add(DateTime.utc_now(), -seconds_ago, :second)
    })
  end

  defp status?(view, key, text),
    do: has_element?(view, "[data-testid=hub-client-state][data-status=#{key}]", words(text))

  defp rows(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  test "the status follows its last call: active, then the time of the last call, or never",
       ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)
    assert status?(view, "never", "Never called")

    old = hub_key!(ctx, name: "old-caller")
    call!(ctx, old, 12 * 60)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, old)
    assert status?(view, "last", "Last call 12 min. ago")

    fresh = hub_key!(ctx, name: "fresh-caller")
    call!(ctx, fresh, 30)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, fresh)
    assert status?(view, "active", "Active now")
  end

  test "a client whose person is off its MCP's list says it can't call it, until they are back",
       ctx do
    mcp = Hub.hub_mcp!(key: "shop", access: :people, actor: ctx.site_admin, tenant: ctx.site.id)

    person =
      create_user_with_permissions!(["admin:dashboard:automation:hub:keys"], site_id: ctx.site.id)

    listed = Hub.hub_mcp_person!(mcp, person, actor: ctx.site_admin)
    key = hub_key!(ctx, name: "theirs", group: "shop", user_id: person.id)
    call!(ctx, key, 30)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, key)
    assert status?(view, "active", "Active now")

    settled(view, fn ->
      Ash.destroy!(listed, action: :remove, actor: ctx.site_admin, tenant: ctx.site.id)
    end)

    assert status?(view, "off_list", "Not on the list any more: it can't call this MCP")
    settled(view, fn -> Hub.hub_mcp_person!(mcp, person, actor: ctx.site_admin) end)
    assert status?(view, "active", "Active now")
  end

  test "a new call turns it active, counts it and lists it first, without a reload", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)
    assert has_element?(view, "[data-testid=hub-client-state][data-status=never]")

    me = self()
    handler = "hub-client-live-#{inspect(me)}"

    :ok =
      :telemetry.attach(handler, @settled, fn _e, _m, _meta, _c -> send(me, :settled) end, nil)

    on_exit(fn -> :telemetry.detach(handler) end)

    HubCall
    |> Ash.Changeset.for_create(
      :log,
      %{client_id: ctx.key.id, group: ctx.key.group, tool: "hub_test.newest", outcome: :ok},
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()

    assert_receive :settled
    render_async(view)

    assert has_element?(view, "[data-testid=hub-client-state][data-status=active]")
    assert has_element?(view, "[data-testid=hub-client-number-calls]", "1")

    assert view
           |> element("[data-testid=hub-client-recent-call]:first-child")
           |> render() =~ "hub_test.newest"
  end

  test "Overview lists the ten newest calls, newest first, with a link to every call", ctx do
    for n <- 1..12, do: call!(ctx, ctx.key, n * 60, "hub_test.call_#{n}")
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)

    rows = rows(view, "[data-testid=hub-client-recent-call]")
    assert Enum.count(rows) == 10
    assert rows |> Enum.at(0) |> LazyHTML.text() =~ "hub_test.call_1"
    refute view |> element("[data-testid=hub-client-recent]") |> render() =~ "hub_test.call_11"

    assert view
           |> element("[data-testid=hub-client-recent-all]")
           |> render() =~ Routes.hub_client_path(ctx.key.id, "calls")
  end

  test "whom it acts as links to People for a reader who may open it, plain text otherwise",
       ctx do
    to = Routes.person_path(ctx.key.user_id)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_hub(conn, :client, ctx.key)
      assert has_element?(view, "a[data-testid=hub-client-head-person][href='#{to}']")
      assert has_element?(view, "a[data-testid=hub-client-acts-as][href='#{to}']")
    end

    hub_only =
      Factory.create_user_with_permissions!(
        ["admin:dashboard:automation:hub", "admin:dashboard:automation:hub:manage"],
        site_id: ctx.site.id
      )

    {:ok, view, _html} = open_hub(log_in(build_conn_for_host(), hub_only), :client, ctx.key)
    assert has_element?(view, "span[data-testid=hub-client-acts-as]")
    refute has_element?(view, "a[data-testid=hub-client-acts-as]")
  end

  test "the Calls tab shows 20 calls a page and the older ones on Show older calls", ctx do
    for n <- 1..25, do: call!(ctx, ctx.key, n * 60)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "calls")

    assert view |> rows("[data-testid=hub-call-row]") |> Enum.count() == 20

    view |> element("[data-role=gervaz-load-more]") |> render_click()
    render_async(view)
    assert view |> rows("[data-testid=hub-call-row]") |> Enum.count() == 25
    refute has_element?(view, "[data-role=gervaz-load-more]")
  end
end
