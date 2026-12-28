# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ConnectionUsePageTest do
  @moduledoc """
  A connection's page reads its use (#72) from what was kept: Used by lists the workflows whose
  steps name it (or says none does), Calls pages its calls newest first and takes a new one as it
  is kept, a call opens in a drawer, and Test it asks the connection's address and puts the
  result on top. A master on All sites reads any site's connection's use.
  """
  # serve_localhost!/1 caches the master site for the whole node; Req.Test's stub is shared with
  # the page's test task.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Connection.Calls
  alias MishkaCmsCore.Localized

  @base "https://93.184.215.14"

  setup :serve_localhost!
  setup :set_req_test_to_shared

  setup %{site: site} do
    stub_net(&Req.Test.json(&1, %{"ok" => true}))
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    connection =
      MishkaAutomation.create_connection!(
        %{name: "Warehouse API", kind: "api_key", base_url: @base, secret: "wh-9f3c-secret"},
        opts
      )

    %{
      admin: admin,
      site_conn: log_in(build_conn_for_host(), admin),
      opts: opts,
      connection: connection
    }
  end

  defp path(connection, tab), do: MishkaAutomationWeb.Routes.connection_path(connection, tab: tab)

  defp workflow!(ctx, name) do
    project = create_project!(%{name: "Shop #{name}"}, ctx.opts)

    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "stock",
          "group" => "main",
          "type" => "http",
          "name" => "Read the stock",
          "settings" => %{"connection" => "warehouse api", "url" => "/stock"}
        }
      ]
    }

    published_workflow!(%{project_id: project.id, draft: draft}, ctx.opts)
  end

  defp call!(ctx, status \\ 200) do
    Calls.record(ctx.connection, {:ok, %{status: status}}, :ok, %{
      method: "GET",
      url: @base <> "/stock",
      ms: 40
    })
  end

  describe "Used by" do
    test "says no workflow uses it yet", ctx do
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, "used"))
      assert has_element?(view, "[data-testid=connection-used-empty]")
      refute has_element?(view, "[data-testid=connection-used-row]")
    end

    test "lists the workflows whose steps name it, with the step", ctx do
      workflow = workflow!(ctx, "Ask the warehouse")
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, "used"))

      assert has_element?(view, "[data-testid=connection-used-row]", "Ask the warehouse")
      assert has_element?(view, "[data-testid=connection-used-row]", "Read the stock")

      assert has_element?(
               view,
               ~s([data-testid=connection-used-row][href="#{MishkaAutomationWeb.Routes.workflow_path(workflow.id)}"])
             )
    end
  end

  describe "a refused connection" do
    setup ctx do
      at = DateTime.add(DateTime.utc_now(), -3, :day)
      connection = Ash.Seed.update!(ctx.connection, %{refused_at: at})
      %{connection: connection, at: MishkaAutomationWeb.Run.Words.local(at, zone(ctx.site.id))}
    end

    test "of another day says the day, on its page and in the list", ctx do
      day = Localized.datetime(ctx.at, :MMMdHm)

      {:ok, _view, html} = live(ctx.site_conn, path(ctx.connection, "calls"))
      assert unmarked(html) =~ "Refused since #{day}"
      assert unmarked(html) =~ "Refused with 401 or 403 at #{day}"

      {:ok, list, _html} =
        live(ctx.site_conn, MishkaAutomationWeb.Routes.settings_path("connections"))

      assert list |> render_async() |> unmarked() =~ "Refused since #{day}"
    end

    test "says its latest call as that call ended, not the refusal before it", ctx do
      call!(ctx, 401)
      call!(ctx, 500)

      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, "calls"))
      band = view |> element("[data-testid=connection-band]") |> render() |> unmarked()

      assert band =~ "500, 40 ms, at"
      refute band =~ "Refused with 401 or 403"
    end
  end

  defp zone(site_id), do: MishkaAutomation.Run.List.zone(site_id)

  describe "Calls" do
    test "says there are none, then takes a new call as it is kept", ctx do
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, "calls"))
      render_async(view)
      assert has_element?(view, "[data-testid=connection-calls-empty]")

      call!(ctx, 401)
      # The broadcast is a message to the page; the next render follows it.
      render(view)

      assert has_element?(view, ~s([data-testid=connection-call-line][data-outcome=refused]))
    end

    test "are still there after another tab, with a call kept meanwhile", ctx do
      call!(ctx)
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, "calls"))
      render_async(view)
      assert length(lines(view)) == 1

      view |> element("[data-testid=record-tabs-used]") |> render_click()
      assert lines(view) == []
      call!(ctx, 401)

      view |> element("[data-testid=record-tabs-calls]") |> render_click()
      render_async(view)
      assert length(lines(view)) == 2
    end

    test "pages them twenty at a time, the refused ones on their own", ctx do
      for _call <- 1..22, do: call!(ctx)
      call!(ctx, 403)

      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, "calls"))
      render_async(view)
      assert view |> element("[data-testid=connection-call-line]") |> has_element?()
      assert length(lines(view)) == 20

      view |> element("[data-testid=connection-calls-more]") |> render_click()
      render_async(view)
      assert length(lines(view)) == 23
      refute has_element?(view, "[data-testid=connection-calls-more]")

      view |> element("[data-testid=connection-calls-bad]") |> render_click()
      render_async(view)
      assert length(lines(view)) == 1

      [line] = lines(view)
      view |> element("##{line}") |> render_click()
      assert has_element?(view, "[data-testid=connection-call]", "403")
    end
  end

  defp lines(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=connection-call-line]")
    |> LazyHTML.attribute("id")
  end

  describe "Test it" do
    test "asks its address and puts the result on top of Calls", ctx do
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, "calls"))
      render_async(view)

      view |> element("[data-testid=connection-test]") |> render_click()
      html = render_async(view)

      assert unmarked(html) =~ "The test passed. It answered 200"
      render(view)
      assert has_element?(view, ~s([data-testid=connection-call-line][data-outcome=answered]))
    end

    test "its green box goes once the connection is paused", ctx do
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, "overview"))
      view |> element("[data-testid=connection-test]") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=connection-band]", "The test passed")

      ctx.connection
      |> Ash.reload!(authorize?: false)
      |> Ash.Changeset.for_update(:update, %{paused: true}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.update!()

      render(view)
      assert has_element?(view, "[data-testid=connection-page]", "No step and no bot can use it.")
      refute has_element?(view, "[data-testid=connection-band]", "The test passed")
    end

    test "a 401 says it was refused again", ctx do
      stub_net(&Plug.Conn.send_resp(&1, 401, "no"))
      {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, "overview"))

      view |> element("[data-testid=connection-test]") |> render_click()
      assert unmarked(render_async(view)) =~ "Refused: 401"
    end
  end

  test "its facts say who added it, with a link to the person, and when it was last tested",
       ctx do
    {:ok, view, _html} = live(ctx.site_conn, path(ctx.connection, "overview"))

    assert has_element?(
             view,
             ~s([data-testid=connection-added-by][href="#{MishkaAutomationWeb.Routes.person_path(ctx.admin.id)}"])
           )

    assert render(view) =~ "Everyone on the site"
    assert Calls.numbers(ctx.connection).last_test_at == nil

    MishkaAutomation.test_connection!(ctx.connection, ctx.opts)
    assert %DateTime{} = Calls.numbers(ctx.connection).last_test_at
  end

  test "its page says that it was not tested, then why its last test failed, then that it is well",
       ctx do
    page = MishkaAutomationWeb.Routes.connection_path(ctx.connection)

    # The site's admin and a master on All sites.
    for conn <- [ctx.site_conn, ctx.conn] do
      ctx.connection
      |> Ash.reload!(authorize?: false)
      |> Ash.Seed.update!(%{taken_at: nil, failed_at: nil, failed_why: nil})

      {:ok, view, _html} = live(conn, page)
      assert unmarked(render(view)) =~ "Not tested yet"
      refute has_element?(view, "[data-testid=connection-failed]")

      stub_net(&Req.Test.transport_error(&1, :nxdomain))
      view |> element("[data-testid=connection-test]") |> render_click()
      render_async(view)

      assert has_element?(view, "[data-testid=connection-failed]", "Its last test failed")
      assert has_element?(view, "[data-testid=connection-failed]", "could not be reached")
      refute unmarked(render(view)) =~ "Healthy"

      stub_net(&Req.Test.json(&1, %{"ok" => true}))
      view |> element("[data-testid=connection-failed] button", "Test it again") |> render_click()
      render_async(view)

      refute has_element?(view, "[data-testid=connection-failed]")
      assert unmarked(render(view)) =~ "Healthy"
    end
  end

  test "a master on All sites reads any site's connection's use", ctx do
    workflow!(ctx, "Ask the warehouse")
    call!(ctx)

    {:ok, view, _html} = live(ctx.conn, path(ctx.connection, "used"))
    assert has_element?(view, "[data-testid=connection-used-row]", "Ask the warehouse")

    {:ok, view, _html} = live(ctx.conn, path(ctx.connection, "calls"))
    render_async(view)
    assert length(lines(view)) == 1
  end
end
