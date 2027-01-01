# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubApiServerPageTest do
  @moduledoc """
  A service with an OpenAPI file on the MCP hub's pages (ADR 0083), against a stand-in
  (`MishkaAutomation.Test.OutsideApi`): "Add a server" asks for the two addresses of an API and
  adds it for a site admin and for a master who picks the site; its page says what its file holds,
  which operations are tools and which cannot be; it is refreshed and removed as any other server.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.HubServer
  alias MishkaAutomation.Test.{Engine, OutsideApi}

  @form "[id^=hub-server-form] form"
  # Put together from parts, so no scanner reads it as a real one.
  @key "sk_" <> "page_90ab" <> "12cd"

  # A press reads the service in the page's own process, so the stub is shared with it.
  setup ctx do
    Req.Test.set_req_test_to_shared(ctx)
    %{api: OutsideApi.start!()}
  end

  defp add_form(conn) do
    {:ok, view, _html} = open_hub(conn)
    view |> element("[data-testid=hub-head-automation\\.hub\\.add_server]") |> render_click()
    render_async(view)
    view
  end

  # Each answer that shows other fields is picked first, as a person does.
  defp filled(view, values) do
    view |> form(@form, form: %{kind: "openapi"}) |> render_change()
    view |> form(@form, form: %{auth: values.auth}) |> render_change()
    form(view, @form, form: Map.delete(values, :kind))
  end

  defp values(api, more \\ %{}),
    do:
      api |> OutsideApi.attrs(Map.merge(%{auth: "key", key_header: "X-API-Key", key: @key}, more))

  defp added!(ctx, attrs \\ %{}) do
    server =
      HubServer
      |> Ash.Changeset.for_create(:add, OutsideApi.attrs(ctx.api, attrs),
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )
      |> Ash.create!()

    Engine.drain()
    row(ctx, server.id)
  end

  defp row(ctx, id), do: Ash.get!(HubServer, id, authorize?: false, tenant: ctx.site.id)
  defp tools(server), do: server.tools |> Enum.map(& &1["name"]) |> Enum.sort()

  # The window's table: the operations it draws, a word in its search, a tick and a press.
  defp operations(page) do
    page
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=hub-operation]")
    |> LazyHTML.attribute("data-operation")
  end

  defp found(page, word) do
    page |> element("#hub-operations-window form") |> render_change(%{"q" => word})
    render_async(page)
  end

  defp tick(page),
    do: page |> element("#hub-operations-window [phx-click=toggle_select]") |> render_click()

  defp press(page, action) do
    page
    |> element("#hub-operations-window [phx-click=bulk_action][phx-value-action=#{action}]")
    |> render_click()

    render_async(page)
  end

  describe "Add a server" do
    test "says which addresses it takes, with the hosts the app's config allows", ctx do
      said = ctx.site_admin_conn |> add_form() |> render() |> unmarked()
      assert said =~ "Only https, and http too for localhost, which the setup of this app allows."

      before = Application.fetch_env!(:mishka_automation, Servers)
      on_exit(fn -> Application.put_env(:mishka_automation, Servers, before) end)
      Application.put_env(:mishka_automation, Servers, private_hosts: [])

      said = ctx.site_admin_conn |> add_form() |> render() |> unmarked()
      assert said =~ "Only https. The hub never calls an address inside your own network."
    end

    test "asks an API for its file and offers no sign-in of each person", ctx do
      view = add_form(ctx.site_admin_conn)
      refute has_element?(view, "[name='form[spec]']")
      person = "A person signs in the first time they use a tool of this server."
      assert view |> render() |> unmarked() =~ person

      view |> form(@form, form: %{kind: "openapi"}) |> render_change()
      said = view |> render() |> unmarked()
      refute said =~ person
      assert said =~ "Nobody signs in: whoever may use this server sees its tools at once"
      assert has_element?(view, "[name='form[spec]']")
      assert has_element?(view, "[name='form[auth]'][value=oauth][disabled]")
      assert has_element?(view, "[name='form[auth]'][value=key]:not([disabled])")
      assert view |> render() |> unmarked() =~ "Not yet for an API."
      assert has_element?(view, "[name='form[auth]'][value=key][checked]")
      refute has_element?(view, "[name='form[auth]'][value=oauth][checked]")
      assert has_element?(view, "[name='form[key]']")

      view |> form(@form, form: %{auth: "none"}) |> render_change()
      view |> form(@form, form: %{kind: "openapi"}) |> render_change()
      assert has_element?(view, "[name='form[auth]'][value=none][checked]")

      view |> form(@form, form: %{kind: "mcp"}) |> render_change()
      refute has_element?(view, "[name='form[spec]']")
      assert has_element?(view, "[name='form[auth]'][value=oauth]:not([disabled])")
    end

    test "adds it for a site admin and opens its page, Reading and then Healthy", ctx do
      ctx.site_admin_conn |> add_form() |> filled(values(ctx.api)) |> render_submit()

      assert [%{id: id, kind: "openapi", health: :reading} = server] =
               Ash.read!(HubServer, authorize?: false, tenant: ctx.site.id)

      assert %{key_header: "X-API-Key", spec: spec} = server
      assert spec == ctx.api.spec

      {:ok, page, html} = open_hub(ctx.site_admin_conn, :server, id)
      assert has_element?(page, "[data-testid=hub-server-health][data-health=reading]")
      refute html =~ @key

      settled(page, fn -> Engine.drain() end)
      assert has_element?(page, "[data-testid=hub-server-health][data-health=healthy]")
      said = page |> element("[data-testid=hub-server-description]") |> render() |> unmarked()
      assert said =~ "Shop API 1.4.0"
      assert said =~ "4 operations"

      facts = page |> element("[data-testid=hub-server-facts]") |> render() |> unmarked()
      assert facts =~ "An API as tools"
      assert facts =~ "OpenAPI 3.1.0 over HTTPS"
    end

    test "adds it for a master on All sites who picks the site", ctx do
      all_sites = create_user_with_permissions!(["admin:dashboard:*"])
      view = build_conn_for_host() |> log_in(all_sites) |> add_form()
      list = "[id^=hub-server-form] [id^=search-select-][id$=-site_id]"

      view
      |> element(list)
      |> render_hook("relation_search", %{"filter" => "site_id", "value" => ctx.site.name})

      view |> element(list <> " [role=option]", ctx.site.name) |> render_click()

      view
      |> filled(values(ctx.api, %{auth: "none"}) |> Map.drop([:key, :key_header]))
      |> render_submit()

      assert [%{kind: "openapi"}] = Ash.read!(HubServer, authorize?: false, tenant: ctx.site.id)
      Engine.drain()
      assert length(MishkaAutomation.Hub.Servers.site_tools(ctx.site.id)) == 4
    end

    test "says in the form what is wrong with an address, and adds nothing", ctx do
      for {more, said} <- [
            {%{spec: ""}, "Give the address of its OpenAPI file."},
            {%{spec: "http://docs.shop.example/openapi.json"}, "Only https"},
            {%{spec: "https://169.254.169.254/openapi.json"}, "inside your own network"},
            {%{url: "https://10.0.0.7/v2"}, "inside your own network"}
          ] do
        view = add_form(ctx.site_admin_conn)
        html = view |> filled(values(ctx.api, more)) |> render_submit()
        assert unmarked(html) =~ said
      end

      assert Ash.read!(HubServer, authorize?: false, tenant: ctx.site.id) == []
    end
  end

  describe "its page" do
    test "says another address and another key its file names, and what cannot be a tool", ctx do
      paths = %{
        "/a" => %{
          "get" => %{
            "operationId" => "good",
            "parameters" => [%{"name" => "edition", "in" => "query"}]
          }
        },
        "/b" => %{"get" => %{"operationId" => "gone_soon", "deprecated" => true}}
      }

      more = %{
        "servers" => [%{"url" => "https://eu.shop.example/v2"}],
        "components" => %{
          "securitySchemes" => %{
            "k" => %{"type" => "apiKey", "in" => "header", "name" => "X-Shop-Key"}
          }
        },
        "security" => [%{"k" => []}]
      }

      OutsideApi.set!(ctx.api, :description, OutsideApi.description(paths, more))
      server = added!(ctx, %{url: ctx.api.url <> "?edition=2"})
      {:ok, page, _html} = open_hub(ctx.site_admin_conn, :server, server)

      words = fn testid ->
        page |> element("[data-testid=#{testid}]") |> render() |> unmarked()
      end

      assert words.("hub-server-description-elsewhere") =~ "https://eu.shop.example/v2"

      assert words.("hub-server-description-elsewhere") =~
               "Calls go only to https://api.shop.example/v2"

      assert words.("hub-server-description-asks") =~ "X-Shop-Key"
      assert words.("hub-server-description-typed") =~ "Its address already says edition"
      assert words.("hub-server-description") =~ "2 operations, 1 of them cannot be a tool"
      assert words.("hub-server-description") =~ "gone_soon"
    end

    test "says that the service refused the key", ctx do
      server = added!(ctx, %{auth: "key", key: @key, key_header: "X-API-Key"})
      {:ok, page, _html} = open_hub(ctx.site_admin_conn, :server, server)
      refute has_element?(page, "[data-testid=hub-server-banner]")

      settled(page, fn ->
        HubServer
        |> Ash.get!(server.id, authorize?: false, tenant: ctx.site.id)
        |> Ash.Changeset.for_update(:note_refused, %{}, authorize?: false)
        |> Ash.update!()
      end)

      band = page |> element("[data-testid=hub-server-banner]") |> render()
      assert band =~ "refused the key at"
    end

    test "of a long file says why it has no tool, for a site admin and a master", ctx do
      OutsideApi.set!(ctx.api, :description, OutsideApi.description(OutsideApi.many(60)))
      server = added!(ctx)

      for conn <- [ctx.site_admin_conn, ctx.master_conn] do
        {:ok, page, _html} = open_hub(conn, :server, server, tab: "tools")
        none = page |> element("[data-testid=hub-server-tools-none]") |> render() |> unmarked()
        assert none =~ "Its file lists 60 operations. Pick the ones that become tools."
      end
    end

    test "picks tools in a window: found by a word, ticked, made tools and taken out", ctx do
      OutsideApi.set!(ctx.api, :description, OutsideApi.description(OutsideApi.many(60)))
      server = added!(ctx)

      for {conn, name} <- [{ctx.site_admin_conn, "thing41"}, {ctx.master_conn, "thing42"}] do
        {:ok, page, _html} = open_hub(conn, :server, server, tab: "tools")
        page |> element("[data-testid=hub-server-pick-tools]") |> render_click()
        render_async(page)
        assert length(operations(page)) == 20

        found(page, name)
        assert operations(page) == [name]
        tick(page)
        settled(page, fn -> press(page, "make_tools") end)
        assert render(page) =~ "1 operation becomes a tool. The hub reads it now."
        assert has_element?(page, "[data-testid=hub-operation-state][data-state=tool]")

        settled(page, fn -> Engine.drain() end)
        assert has_element?(page, "[data-testid=hub-server-tool]", "outside:shop:#{name}")
      end

      assert ["thing41", "thing42"] = ctx |> row(server.id) |> tools()

      {:ok, page, _html} = open_hub(ctx.site_admin_conn, :server, server)
      page |> element("[data-testid=hub-server-head-pick]") |> render_click()
      render_async(page)
      found(page, "thing42")
      tick(page)
      settled(page, fn -> press(page, "take_out") end)
      Engine.drain()
      assert ["thing41"] = ctx |> row(server.id) |> tools()
    end

    test "says when none of the rows ticked can move, and keeps them ticked", ctx do
      server = added!(ctx)
      {:ok, page, _html} = open_hub(ctx.site_admin_conn, :server, server, tab: "tools")
      page |> element("[data-testid=hub-server-pick-tools]") |> render_click()
      render_async(page)
      found(page, "readOrder")
      tick(page)
      press(page, "make_tools")
      assert render(page) =~ "None of them can become a tool."
      assert has_element?(page, "[phx-click=bulk_action][phx-value-action=take_out]")
      assert %{picked: nil} = row(ctx, server.id)
    end

    test "offers no picking to a person who only reads the hub, nor on a paused API", ctx do
      server = added!(ctx)
      button = "[data-testid=hub-server-pick-tools]"

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:hub"], site_id: ctx.site.id)

      tab = fn conn ->
        {:ok, page, _html} = open_hub(conn, :server, server, tab: "tools")
        assert has_element?(page, "[data-testid=hub-server-tool]")
        page
      end

      assert has_element?(tab.(ctx.site_admin_conn), button)
      refute has_element?(tab.(log_in(build_conn_for_host(), reader)), button)

      server
      |> Ash.Changeset.for_update(:pause, %{}, actor: ctx.site_admin, tenant: ctx.site.id)
      |> Ash.update!()

      refute has_element?(tab.(ctx.site_admin_conn), button)
    end

    test "says how an API is kept safe, and reads its tools again on a press", ctx do
      server = added!(ctx)
      {:ok, page, html} = open_hub(ctx.site_admin_conn, :server, server, tab: "safety")
      assert unmarked(html) =~ "Another address its file names"
      assert has_element?(page, "[data-testid=hub-server-limits]", "200 tools")

      {:ok, page, _html} = open_hub(ctx.site_admin_conn, :server, server, tab: "tools")
      assert has_element?(page, "[data-testid=hub-server-tool]", "outside:shop:readorder")

      OutsideApi.set!(ctx.api, :description, OutsideApi.description(OutsideApi.many(1)))

      settled(page, fn ->
        page |> element("[data-testid=hub-server-refresh-now]") |> render_click()
      end)

      assert has_element?(page, "[data-testid=hub-server-tool]", "outside:shop:thing1")
      refute has_element?(page, "[data-testid=hub-server-tool]", "outside:shop:readorder")
    end

    test "is removed with a reason, and its tools with it", ctx do
      server = added!(ctx)
      {:ok, page, _html} = open_hub(ctx.site_admin_conn, :server, server)

      page |> element("[data-testid=hub-server-head-remove]") |> render_click()
      render_submit(page, "question_confirm", %{"reason" => "We moved to another shop"})

      assert has_element?(page, "[data-testid=hub-server-health][data-health=removed]")
      assert %{removed_why: "We moved to another shop"} = row(ctx, server.id)
      assert MishkaAutomation.Hub.Servers.site_tools(ctx.site.id) == []
    end
  end
end
