# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubPageTest do
  @moduledoc """
  The MCP hub page (#181) and One client (#67), through the kit an extension tests its own
  sections with (`MishkaAutomation.Test.HubPageCase`): the address card counts its numbers, the
  Clients list keeps to the reader's site and to what the reader may see, a new key is shown once
  and never again, a call through the hub slides into the log live, and on One client a revoke
  needs a reason, a rotate stops the old key, and a change of access is what the next call gets.
  """
  use MishkaAutomation.Test.HubPageCase

  import MishkaAutomation.ConnCase, only: [press_escape: 1]
  import MishkaAutomation.Test.Knowledge, only: [stub_embedder: 2]

  require Ash.Query

  alias MishkaAutomation.Hub.{Auth, Call, Caller, Catalog, Key, ToolVectors}
  alias MishkaAutomation.Hub.Page.{Facts, McpPage}
  alias MishkaAutomation.{HubCall, HubClient, Tools}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Leaving
  alias MishkaAutomationWeb.Hub.Sections
  alias MishkaCmsCore.Accounts.AdminSite
  alias Phoenix.LiveView.AsyncResult

  defp row_text(view, name) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=hub-client-row]")
    |> Enum.find(&(&1 |> LazyHTML.text() |> unmarked() |> String.contains?(name)))
    |> LazyHTML.text()
    |> unmarked()
  end

  defp text_of(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> unmarked()
    |> String.trim()
  end

  defp sign_in(site, token, group) do
    build_conn()
    |> Plug.Conn.assign(:current_site, site)
    |> Plug.Conn.put_req_header("authorization", "Bearer " <> token)
    |> Auth.caller(group)
  end

  defp caller(client, user) do
    {:ok, caller} =
      Caller.builder(%{
        user: user,
        site_id: client.site_id,
        client_id: client.id,
        client_name: client.name,
        group: client.group,
        read_only: client.read_only
      })

    caller
  end

  # The full-list budget for one test: the CMS's derived tools put a big group over the window,
  # so a test of a list in full sets one it fits in.
  defp budget(tokens) do
    before = Application.get_env(:mishka_automation, :hub_full_budget)
    Application.put_env(:mishka_automation, :hub_full_budget, tokens)

    on_exit(fn ->
      if before,
        do: Application.put_env(:mishka_automation, :hub_full_budget, before),
        else: Application.delete_env(:mishka_automation, :hub_full_budget)
    end)
  end

  describe "each site's own address" do
    defp site_on!(host) do
      site = create_site!(host: host, active: true)
      cache_site(site)
      :ok = MishkaCmsCore.Install.Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
      site
    end

    defp shown_address(view) do
      view
      |> element("[data-testid=hub-address-url]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> unmarked()
      |> String.replace(~r/\s+/, "")
    end

    test "a master sees the picked site's host, and the master site's with its badge on All sites",
         ctx do
      a = site_on!("site-a.localhost")
      b = site_on!("site-b.localhost")

      for site <- [a, b] do
        :ok = AdminSite.keep(ctx.master, site.id)
        {:ok, view, _html} = open_hub(ctx.master_conn)
        assert shown_address(view) == hub_address(site, "all")
        assert shown_address(view) =~ site.host
        refute has_element?(view, "[data-testid=hub-master-site]")
      end

      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn)
      {:ok, master_site} = MishkaCmsCore.Runtime.States.SiteState.get_by_master()
      assert shown_address(view) == hub_address(master_site.id, "all")
      assert has_element?(view, "[data-testid=hub-master-site]", "Master site")

      {:ok, view, _html} = open_hub(ctx.master_conn, :mcp, "read")
      assert has_element?(view, "[data-testid=hub-mcp-head-copy]")
      assert has_element?(view, "[data-testid=hub-master-site]")
    end

    test "the second step follows the way picked in the setup: a sign-in, or a key" do
      a = site_on!("site-a.localhost")
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: a.id)

      {:ok, view, _html} =
        open_hub(log_in(build_conn_for_host("site-a.localhost"), admin))

      step = &(view |> element("[data-testid=hub-step][data-step-way=#{&1}]") |> render())

      # What the browser hides or shows by the setup's `data-way`.
      assert step.("browser") =~ "group-has-[[data-way=key]]/address:hidden"
      assert step.("browser") =~ "Sign in once"
      assert step.("key") =~ ~s(hidden group-has-[[data-way=key]]/address:block)
      assert step.("key") =~ "MISHKA_MCP_KEY"
      refute step.("key") =~ "Sign in once"

      view |> element("#hub-address-connect [data-testid=hub-connect-way-key]") |> render_click()
      assert has_element?(view, "[data-testid=hub-address] #hub-address-connect[data-way=key]")
    end

    test "a site admin sees their own site's host on the hub, an MCP, a client and a tool", ctx do
      a = site_on!("site-a.localhost")
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: a.id)
      conn = log_in(build_conn_for_host("site-a.localhost"), admin)
      key = hub_key!(%{site: a, site_admin: admin}, name: "a-key", group: "read")

      {:ok, view, _html} = open_hub(conn)
      assert shown_address(view) == hub_address(a, "all")
      refute has_element?(view, "[data-testid=hub-master-site]")

      {:ok, view, _html} = open_hub(conn, :mcp, "read", tab: "connect")
      assert has_element?(view, "[data-testid=hub-mcp-connect-row]", hub_address(a, "read"))

      {:ok, view, _html} = open_hub(conn, :client, key)
      assert has_element?(view, "[data-testid=hub-client-facts]", hub_address(a, "read"))

      {:ok, view, _html} = open_hub(conn, :tool, "workflows.read")
      assert has_element?(view, "[data-testid=tool-hub-group]", "site-a.localhost")
      refute render(view) =~ hub_address(ctx.site, "all")
    end
  end

  describe "the hub page" do
    test "a master and a site admin both see the address and its counted numbers", ctx do
      # What the site offers: a tool its own rule keeps for a person (ADR 0026) is offered nowhere,
      # and a master's tool is counted for a master only.
      for {conn, user} <- [{ctx.master_conn, ctx.master}, {ctx.site_admin_conn, ctx.site_admin}] do
        tools = Catalog.count(Catalog.site_tools(ctx.site.id, user)).tools
        {:ok, view, html} = open_hub(conn)

        assert html =~ hub_address(ctx.site, "all")

        assert html =~
                 "claude mcp add --transport http #{MishkaAutomation.Hub.Connect.client_name(ctx.site.id, "all")} #{hub_address(ctx.site, "all")}"

        assert has_element?(view, "[data-testid=hub-number-tools]", to_string(tools))
        assert has_element?(view, "[data-testid=hub-number-calls]", "0")

        assert has_element?(
                 view,
                 "[data-testid=hub-group-read] [data-testid=hub-group-open][href$='/automation/hub/mcps/read']"
               )

        assert has_element?(view, "[data-testid=hub-section-automation\\.hub\\.tryout]")
      end
    end

    test "a master on All sites sees every site's keys, each with its site, and every site's numbers",
         ctx do
      other = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      hub_key!(ctx, actor: ctx.master, name: "elsewhere", site_id: other.id)
      :ok = AdminSite.keep(ctx.master, AdminSite.all())

      {:ok, view, _html} = open_hub(ctx.master_conn, :clients)

      assert has_element?(view, "[data-testid=hub-client-name]", "ci-read")
      assert has_element?(view, "[data-testid=hub-client-name]", "elsewhere")
      assert has_element?(view, "[data-testid=hub-client-site]")

      {:ok, hub, _html} = open_hub(ctx.master_conn)
      render_async(hub)
      refute has_element?(hub, "[data-testid=hub-number-calls]", "—")
      assert has_element?(hub, "[data-testid=hub-number-calls]", "0")
    end

    test "a master on All sites sees a person by name in the list and on the key, never the address",
         ctx do
      key = hub_key!(ctx, actor: ctx.master, name: "master-key")
      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      name = MishkaAutomation.People.display(ctx.master)
      email = to_string(ctx.master.email)

      {:ok, view, _html} = open_hub(ctx.master_conn, :clients)
      assert has_element?(view, "[data-testid=hub-client-row]", words("as " <> name))
      refute has_element?(view, "[data-testid=hub-client-row]", words(email))

      {:ok, view, _html} = open_hub(ctx.master_conn, :client, key)
      assert has_element?(view, "[data-testid=hub-client-facts]", words(name))
      refute has_element?(view, "[data-testid=hub-client-facts]", words(email))
    end

    test "the page's facts are read in a few queries, however many keys the site has", ctx do
      read = fn -> Facts.read(ctx.site_admin, ctx.site.id, "http://localhost") end
      {{:ok, _facts}, few} = queries(read)

      for n <- 1..5, do: hub_key!(ctx, name: "more-#{n}")
      {{:ok, %{clients: %{all: 6}}}, many} = queries(read)

      assert length(many) == length(few)
      assert Enum.drop(few, 6) == [], "more than 6 queries: #{inspect(few)}"
    end

    test "a client's row says how many calls it made today, never another day's or client's",
         ctx do
      other_key = hub_key!(ctx, name: "other-key")
      day = fn ago -> DateTime.add(DateTime.utc_now(), -ago, :second) end

      for {client, at} <- [{ctx.key, 0}, {ctx.key, 5}, {ctx.key, 2 * 86_400}, {other_key, 0}] do
        Ash.Seed.seed!(HubCall, %{
          site_id: ctx.site.id,
          client_id: client.id,
          group: "read",
          tool: "blog:blog_post:read",
          outcome: :ok,
          ms: 12,
          inserted_at: day.(at)
        })
      end

      for conn <- [ctx.master_conn, ctx.site_admin_conn] do
        {:ok, view, _html} = open_hub(conn, :clients)

        assert row_text(view, "ci-read") =~ "2 calls today"
        assert row_text(view, "other-key") =~ "1 call today"
      end
    end

    test "a master on All sites sees each client's calls today too", ctx do
      Ash.Seed.seed!(HubCall, %{
        site_id: ctx.site.id,
        client_id: ctx.key.id,
        group: "read",
        tool: "blog:blog_post:read",
        outcome: :ok
      })

      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn, :clients)
      assert row_text(view, "ci-read") =~ "1 call today"
    end

    test "an inside server's name opens its page, and See its tools opens the Library",
         ctx do
      tool = Catalog.tools() |> Enum.find(&(&1.source != nil))
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      row = "[data-testid=hub-server-row][data-server='#{tool.source}']"

      assert has_element?(
               view,
               row <>
                 ~s( a[data-testid=hub-server-name][href="#{MishkaAutomationWeb.Routes.hub_site_server_path(tool.source)}"])
             )

      assert has_element?(
               view,
               row <>
                 " a.whitespace-nowrap[data-testid=hub-server-see-tools][href*='/automation/library']",
               "See its tools"
             )
    end

    test "a server's row has 24 bars, and a call of its tool lands in the bar of its hour",
         ctx do
      tool = Catalog.tools() |> Enum.find(&(&1.source != nil))
      two_hours_ago = DateTime.add(DateTime.utc_now(), -2 * 3600, :second)

      for {site, n} <- [{ctx.site, 3}, {create_site!(), 5}], _call <- 1..n do
        Ash.Seed.seed!(HubCall, %{
          site_id: site.id,
          group: "all",
          tool: tool.name,
          outcome: :ok,
          ms: 40,
          inserted_at: two_hours_ago
        })
      end

      for conn <- [ctx.master_conn, ctx.site_admin_conn] do
        {:ok, view, _html} = open_hub(conn)
        row = "[data-testid=hub-server-row][data-server='#{tool.source}']"

        assert has_element?(view, row <> " [data-testid=hub-server-bars][data-calls='3']")

        assert has_element?(
                 view,
                 row <> " [data-testid=hub-server-bar]:nth-child(22)[data-calls='3']"
               )

        assert has_element?(view, row <> " [data-testid=hub-server-wait]", words("40 ms"))

        bars =
          view
          |> render()
          |> LazyHTML.from_fragment()
          |> LazyHTML.query(row <> " [data-testid=hub-server-bar]")

        assert length(Enum.to_list(bars)) == 24
      end
    end

    test "Clients keeps to the site: another site's key is never listed", ctx do
      other = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      hub_key!(ctx, actor: ctx.master, name: "elsewhere", site_id: other.id)

      for conn <- [ctx.master_conn, ctx.site_admin_conn] do
        {:ok, view, _html} = open_hub(conn, :clients)

        assert has_element?(view, "[data-testid=hub-client-name]", "ci-read")
        refute has_element?(view, "[data-testid=hub-client-name]", "elsewhere")
      end
    end

    test "a person who holds only the keys area sees only their own keys", ctx do
      maker =
        create_user_with_permissions!(["admin:dashboard:automation:hub:keys"],
          site_id: ctx.site.id
        )

      hub_key!(ctx, actor: maker, name: "mine")

      {:ok, view, _html} =
        open_hub(log_in(build_conn_for_host(), maker), :clients)

      assert has_element?(view, "[data-testid=hub-client-name]", "mine")
      refute has_element?(view, "[data-testid=hub-client-name]", "ci-read")
    end

    test "without the hub's area the page is refused", ctx do
      outsider =
        create_user_with_permissions!(["admin:dashboard:automation:project"],
          site_id: ctx.site.id
        )

      assert {:error, {_kind, _to}} =
               live(log_in(build_conn_for_host(), outsider), "/admin/dashboard/automation/hub")
    end

    test "the Clients card lists a key that is not connected, and the page's Connected now keeps to the ones that call",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :hub, nil, clients: "all")
      assert has_element?(view, "[data-testid=hub-client-row][data-state=idle]", "ci-read")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :clients, nil, state: "connected")
      refute has_element?(view, "[data-testid=hub-client-name]", "ci-read")
      assert has_element?(view, "[data-testid=hub-client-empty]", "No client matches")
    end

    test "Escape on a typed access key asks before it is lost", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      view |> element("[data-testid=hub-head-automation\\.hub\\.new_key]") |> render_click()
      render_async(view)

      view
      |> form("[id^=hub-key-form] form")
      |> render_change(%{"form" => %{"name" => "laptop"}})

      render(view)
      assert press_escape(view) =~ "Discard your changes?"
      assert has_element?(view, "[id^=hub-key-form] form")
    end

    test "Back asks over a typed access key and a typed server", ctx do
      for {button, form, field} <- [
            {"new_key", "[id^=hub-key-form] form", "name"},
            {"add_server", "[id^=hub-server-form] form", "name"}
          ] do
        {:ok, view, _html} = open_hub(ctx.site_admin_conn)
        view |> element("[data-testid=hub-head-automation\\.hub\\.#{button}]") |> render_click()
        render_async(view)
        view |> form(form) |> render_change(%{"form" => %{field => "laptop"}})

        Leaving.assert_window_held(
          view,
          "/admin/dashboard/automation",
          form <> " input[value=laptop]"
        )
      end
    end

    test "making a key shows the clear key once, then never again", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      view |> element("[data-testid=hub-head-automation\\.hub\\.new_key]") |> render_click()
      render_async(view)

      view
      |> form("[id^=hub-key-form] form")
      |> render_submit(%{
        "form" => %{
          "name" => "nightly-report",
          "group" => "read",
          "calls_a_minute" => "30",
          "ends_in_days" => "30"
        }
      })

      token = view |> element("[data-testid=hub-key-token]") |> render() |> clear_key()
      assert "mhub_" <> _rest = token

      client =
        HubClient
        |> Ash.Query.for_read(:read, %{}, tenant: ctx.site.id, authorize?: false)
        |> Ash.Query.filter(name == "nightly-report")
        |> Ash.read_one!()

      assert client.prefix == Key.prefix(token)
      assert MishkaAutomation.Test.Hub.hub_key_client(token).id == client.id
      assert client.calls_a_minute == 30

      view |> element("[data-testid=hub-key-done]") |> render_click()
      refute render(view) =~ token

      {:ok, _view, html} = open_hub(ctx.site_admin_conn, :client, client, tab: "key")
      refute html =~ token
      assert html =~ client.prefix
    end

    test "a site admin's key starts read only, and turning it off makes one that may change things",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      view |> element("[data-testid=hub-head-automation\\.hub\\.new_key]") |> render_click()
      render_async(view)

      assert has_element?(view, "[id^=hub-key-form] input[name='form[read_only]'][checked]")

      view
      |> form("[id^=hub-key-form] form")
      |> render_submit(%{
        "form" => %{
          "name" => "page-editor",
          "group" => "content",
          "read_only" => "false",
          "calls_a_minute" => "30"
        }
      })

      assert has_element?(view, "[data-testid=hub-key-token]")

      client =
        HubClient
        |> Ash.Query.for_read(:read, %{}, tenant: ctx.site.id, authorize?: false)
        |> Ash.Query.filter(name == "page-editor")
        |> Ash.read_one!()

      refute client.read_only
      assert client.user_id == ctx.site_admin.id
    end

    test "a key that acts as a site user is read only, its toggle locked; staff unlock it", ctx do
      site_user = create_user!(site_id: ctx.site.id, email: unique_email("plain"))

      staff =
        create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      view |> element("[data-testid=hub-head-automation\\.hub\\.new_key]") |> render_click()
      render_async(view)

      toggle = "[id^=hub-key-form] input[name='form[read_only]']"
      picker = "[id^=search-select-hub-key-form][id$=-user_id]"

      pick =
        &render_hook(element(view, picker), "relation_select", %{
          "filter" => "user_id",
          "id" => &1.id,
          "label" => to_string(&1.email)
        })

      refute has_element?(view, toggle <> "[disabled]")

      pick.(site_user)
      assert has_element?(view, toggle <> "[checked][disabled]")
      assert render(view) =~ "Only staff of this site may hold a key that changes things."

      pick.(staff)
      refute has_element?(view, toggle <> "[disabled]")
      refute render(view) =~ "Only staff of this site may hold a key that changes things."
    end

    test "It acts as finds a person by name or address, each as Name - email - site", ctx do
      n = System.unique_integer([:positive])
      qa = create_user!(site_id: ctx.site.id, email: "qa-site-admin#{n}@example.com")
      lena = create_user!(site_id: ctx.site.id, email: "lf#{n}@example.com")
      Ash.Seed.update!(lena, %{name: "Lena Fischer"})
      other = create_site!()
      elsewhere = create_user!(site_id: other.id, email: "qa-site-other#{n}@example.com")
      master = create_user_with_permissions!(["*"], email: "qa-site-master#{n}@example.com")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      view |> element("[data-testid=hub-head-automation\\.hub\\.new_key]") |> render_click()
      render_async(view)

      picker = "[id^=search-select-hub-key-form][id$=-user_id]"
      options = "[id^=hub-key-form][id$=-field-user_id]"

      search = fn text ->
        view
        |> element(picker)
        |> render_hook("relation_search", %{"filter" => "user_id", "value" => text})

        render_async(view)
      end

      search.("Qa Site")
      listed = text_of(view, options)
      assert listed =~ "Qa Site Admin#{n} - qa-site-admin#{n}@example.com - #{ctx.site.name}"
      refute listed =~ to_string(elsewhere.email)
      refute listed =~ to_string(master.email)

      search.("Lena")
      assert text_of(view, options) =~ "Lena Fischer - lf#{n}@example.com - #{ctx.site.name}"

      search.("qa-site")
      listed = text_of(view, options)
      assert listed =~ to_string(qa.email)
      refute listed =~ to_string(elsewhere.email)
      refute listed =~ to_string(master.email)
    end

    test "a name that is not small letters, digits and - is refused", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      view |> element("[data-testid=hub-head-automation\\.hub\\.new_key]") |> render_click()
      render_async(view)

      html =
        view
        |> form("[id^=hub-key-form] form")
        |> render_submit(%{
          "form" => %{"name" => "Nightly Report", "group" => "read", "calls_a_minute" => "60"}
        })

      assert html =~ "Small letters, digits"
      refute has_element?(view, "[data-testid=hub-key-token]")
    end

    test "a call through the hub slides into the log live", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      assert has_element?(view, "[data-testid=hub-call-empty]")

      settled(view, fn ->
        Call.run(caller(ctx.key, ctx.site_admin), "nothing:here:at_all", %{})
      end)

      assert has_element?(
               view,
               "[data-testid=hub-call-row][data-outcome=refused]",
               "nothing:here:at_all"
             )

      assert has_element?(view, "[data-testid=hub-call-line]", "ci-read")
    end

    test "a master on All sites reads every site's calls with their clients", ctx do
      Call.run(caller(ctx.key, ctx.site_admin), "nothing:here:at_all", %{})
      :ok = AdminSite.keep(ctx.master, AdminSite.all())

      {:ok, view, _html} = open_hub(ctx.master_conn)

      assert has_element?(view, "[data-testid=hub-call-row]", "nothing:here:at_all")
      assert has_element?(view, "[data-testid=hub-call-line]", "ci-read")
    end

    test "a call opens its drawer with what it kept", ctx do
      Call.run(caller(ctx.key, ctx.site_admin), "nothing:here:at_all", %{})
      [call] = Ash.read!(HubCall, tenant: ctx.site.id, authorize?: false)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      render_click(view, "hub_call_open", %{"id" => call.id})

      assert has_element?(view, "[data-testid=hub-drawer-call]", "nothing:here:at_all")
      assert has_element?(view, "[data-testid=hub-drawer-call]", "refused")
    end

    test "the call log says which calls leave a line, so its counts make sense", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      for word <- ~w(find_tools describe_tool lua_docs decision_status),
          do: assert(has_element?(view, "[data-testid=hub-calls-help]", word))
    end

    test "a call refused for its input says what it did wrong, its drawer the sentence", ctx do
      refused = [
        {"find_tools", :unknown, "input.x is not taken here.", "a key the tool does not take"},
        {"call_tool", :value, "input.name is missing.", "a value out of range or of the wrong"},
        {"describe_tool", :long, "input.name is at most 200 letters.", "input too long"}
      ]

      for {tool, kind, said, _label} <- refused,
          do: :ok = Call.refused_input(caller(ctx.key, ctx.site_admin), tool, kind, said)

      calls = Ash.read!(HubCall, tenant: ctx.site.id, authorize?: false)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      for {tool, _kind, said, label} <- refused do
        assert has_element?(view, "[data-testid=hub-call-row][data-outcome=refused]", label)

        call = Enum.find(calls, &(&1.tool == tool))
        render_click(view, "hub_call_open", %{"id" => call.id})

        assert has_element?(view, "[data-testid=hub-drawer-call]", label)
        assert has_element?(view, "[data-testid=hub-call-refusal]", said)
        refute has_element?(view, "[data-testid=hub-drawer-call]", "What it kept of the answer")
      end
    end

    test "a built-in MCP's card opens its own page with its address", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      {:error, {:live_redirect, %{to: to}}} =
        view
        |> element("[data-testid=hub-group-read] [data-testid=hub-group-open]")
        |> render_click()

      assert to =~ "/automation/hub/mcps/read"
    end

    test "Outside servers start empty, and OAuth clients say how an agent signs in", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :hub, nil, servers: "out")
      assert has_element?(view, "[data-testid=hub-server-empty]", "No outside server yet")
      refute has_element?(view, "[data-testid=hub-server-row]")

      view |> element("[data-testid=hub-more-oauth]") |> render_click()
      assert has_element?(view, "[data-testid=hub-drawer-oauth]", "consent page")
      refute has_element?(view, "[data-testid=hub-drawer-oauth]", "Planned in issue")
    end

    test "Find, describe, call runs a tool through the door as the person, read only", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      view |> form("[data-testid=hub-tryout] form") |> render_change(%{"q" => "zzzz-qqqq"})
      assert has_element?(view, "[data-testid=hub-tryout-none]", "zzzz-qqqq")
    end

    test "the box says how a tool is found: by words, and on Enter by meaning too on a site with a model",
         ctx do
      by = "[data-testid=hub-tryout-by]"
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      assert has_element?(view, by, "this site has no embedding model")

      stub_embedder(ctx.site, [["workflow", "conveyor"]])
      ref = watch_telemetry([ToolVectors.embedded_event()])
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      box = form(view, "[data-testid=hub-tryout] form", %{"q" => "conveyor"})

      render_change(box)
      assert has_element?(view, by, "Press Enter to find by meaning too")
      assert has_element?(view, "[data-testid=hub-tryout-none]", "conveyor")

      render_submit(box)
      render_async(view)
      assert has_element?(view, by, "press Enter again in a moment")
      assert_receive {[_, _, _, :embedded], ^ref, _count, %{ok?: true}}

      render_submit(box)
      render_async(view)
      assert has_element?(view, by <> "[data-by=meaning]", "by meaning")
      assert has_element?(view, "[data-testid=hub-tryout-tool]")
    end
  end

  describe "one client, as the design lays it out" do
    test "its numbers are over the tabs, and each bar holds the calls of its hour", ctx do
      other_key = hub_key!(ctx, name: "other-key")
      hour = DateTime.utc_now() |> Map.merge(%{minute: 5, second: 0, microsecond: {0, 6}})

      for {client, ago} <- [{ctx.key, 0}, {ctx.key, 0}, {ctx.key, 3_600}, {other_key, 0}] do
        Ash.Seed.seed!(HubCall, %{
          site_id: ctx.site.id,
          client_id: client.id,
          group: "read",
          tool: "blog:blog_post:read",
          outcome: :ok,
          ms: 12,
          inserted_at: DateTime.add(hour, -ago, :second)
        })
      end

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)
      render_async(view)

      assert has_element?(view, "[data-testid=hub-client-numbers] ~ [data-testid=record-tabs]")
      assert has_element?(view, "[data-testid=hub-client-bars] [data-calls]:nth-child(24)")
      refute has_element?(view, "[data-testid=hub-client-bars] [data-calls]:nth-child(25)")
      assert has_element?(view, "[data-testid=hub-client-bars] [data-calls='2']:nth-child(24)")
      assert has_element?(view, "[data-testid=hub-client-bars] [data-calls='1']:nth-child(23)")
      assert has_element?(view, "[data-testid=hub-client-bars]", "now")

      # The number is the calls of today, UTC: in the day's first hour the one an hour ago is
      # yesterday's.
      today =
        Enum.count(
          [0, 0, 3_600],
          &(hour |> DateTime.add(-&1) |> DateTime.to_date() == DateTime.to_date(hour))
        )

      assert has_element?(view, "[data-testid=hub-client-number-calls]", to_string(today))
    end

    test "its Calls tab counts a refused input as Refused, and its drawer says the sentence",
         ctx do
      said = "limit must be a whole number from 1 to 20."
      :ok = Call.refused_input(caller(ctx.key, ctx.site_admin), "call_tool", :value, said)
      [call] = Ash.read!(HubCall, tenant: ctx.site.id, authorize?: false)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)
      render_async(view)

      assert has_element?(view, "[data-testid=hub-client-number-refused]", "1")

      render_click(view, "hub_call_open", %{"id" => call.id})
      assert has_element?(view, "[data-testid=hub-call-refusal]", said)
    end

    test "the Who it is block holds whom it acts as, and What the hub does for it is there",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)

      assert has_element?(view, "[data-testid=hub-client-facts]", "Who it is")
      assert has_element?(view, "[data-testid=hub-client-facts]", "Acts as")
      assert has_element?(view, "[data-testid=hub-client-overview]", "What the hub does for it")
    end
  end

  describe "one client" do
    test "a tool group reads as its label, and a group no extension declares as its key" do
      assert Facts.group_label("dev") == "Automation"
      assert Facts.group_label("read") == "Read only"
      assert Facts.group_label("gone-away") == "gone-away"
    end

    test "its tool group reads as the group's name, never its key", ctx do
      key = hub_key!(ctx, name: "builder", group: "dev")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, key)
      assert text_of(view, "[data-testid=hub-client-group]") == "Automation"

      facts = text_of(view, "[data-testid=hub-client-facts]")
      assert facts =~ ~r/Tool group\s*Automation/
      refute facts =~ ~r/Tool group\s*dev/
    end

    test "a site admin opens their site's client; another site's is not here", ctx do
      other = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      elsewhere = hub_key!(ctx, actor: ctx.master, name: "elsewhere", site_id: other.id)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)
      assert has_element?(view, "h1", "ci-read")

      assert has_element?(
               view,
               "[data-testid=hub-client-facts]",
               hub_address(ctx.site, "read")
             )

      assert has_element?(view, "[data-testid=hub-client-number-calls]")

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, elsewhere)
      assert has_element?(view, "[data-testid=hub-client-not-here]")
    end

    test "revoke needs a reason, and then the key is refused", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)

      view |> element("[data-testid=hub-client-head-revoke]") |> render_click()
      render_submit(view, "question_confirm", %{"reason" => ""})

      assert is_nil(
               Ash.get!(HubClient, ctx.key.id, tenant: ctx.site.id, authorize?: false).revoked_at
             )

      render_submit(view, "question_confirm", %{"reason" => "The script is gone"})
      revoked = Ash.get!(HubClient, ctx.key.id, tenant: ctx.site.id, authorize?: false)
      assert revoked.revoked_why == "The script is gone"
      assert has_element?(view, "[data-testid=hub-client-state]", "Revoked")
      refute has_element?(view, "[data-testid=hub-client-head-revoke]")

      assert {:error, :unauthorized} = sign_in(ctx.site, ctx.key.__metadata__.token, "read")
    end

    test "rotate shows the new key once and the old one stops", ctx do
      old = ctx.key.__metadata__.token
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)

      view |> element("[data-testid=hub-client-head-rotate]") |> render_click()
      render_submit(view, "question_confirm", %{})

      new = view |> element("[data-testid=hub-key-token]") |> render() |> clear_key()
      assert "mhub_" <> _rest = new
      refute new == old
      assert has_element?(view, "[data-testid=hub-key-old]", "The old key stopped.")

      # As a new key's window: where it goes, for the agent picked.
      connect = "#hub-key-drawer [data-testid=hub-connect-text]"
      assert has_element?(view, connect, "/mcp/read")
      assert has_element?(view, connect, "MISHKA_MCP_KEY")
      refute has_element?(view, connect, new)
      assert has_element?(view, connect, "read -rs MISHKA_MCP_KEY")
      refute has_element?(view, connect, new)

      assert {:error, :unauthorized} = sign_in(ctx.site, old, "read")
      assert {:ok, %Caller{client_id: id}} = sign_in(ctx.site, new, "read")
      assert id == ctx.key.id

      view |> element("[data-testid=hub-key-done]") |> render_click()
      refute render(view) =~ new
      refute has_element?(view, "[data-testid=hub-client-head-rotate_now]")
    end

    test "on a site that keeps old keys a while, Rotate keeps it and Stop the old key now does not",
         ctx do
      MishkaCmsCore.Settings.put("automation.hub.rotate_overlap_minutes", 30,
        site_id: ctx.site.id
      )

      old = ctx.key.__metadata__.token
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)

      view |> element("[data-testid=hub-client-head-rotate]") |> render_click()
      assert render(view) =~ "30 more minutes"
      render_submit(view, "question_confirm", %{})

      kept = view |> element("[data-testid=hub-key-token]") |> render() |> clear_key()
      assert {:ok, %Caller{}} = sign_in(ctx.site, old, "read")
      assert unmarked(render(view)) =~ "The old key works for 30 more minutes."
      view |> element("[data-testid=hub-key-done]") |> render_click()

      view |> element("[data-testid=hub-client-head-rotate_now]") |> render_click()
      assert has_element?(view, "#admin-question", "cannot be taken back")
      render_submit(view, "question_confirm", %{})

      new = view |> element("[data-testid=hub-key-token]") |> render() |> clear_key()

      for token <- [old, kept],
          do: assert({:error, :unauthorized} = sign_in(ctx.site, token, "read"))

      assert {:ok, %Caller{client_id: id}} = sign_in(ctx.site, new, "read")
      assert id == ctx.key.id
    end

    test "a change of access is what the next call gets", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)

      view |> element("[data-testid=hub-client-head-change_scope]") |> render_click()
      render_async(view)

      view
      |> element("[id^=search-select-hub-scope-form][id$=-group]")
      |> render_hook("relation_select", %{"filter" => "group", "id" => "dev", "label" => "Dev"})

      view
      |> form("[id^=hub-scope-form] form")
      |> render_submit(%{
        "form" => %{"calls_a_minute" => "12", "why" => "It reads runs now"}
      })

      changed = Ash.get!(HubClient, ctx.key.id, tenant: ctx.site.id, authorize?: false)
      assert changed.group == "dev"
      assert changed.calls_a_minute == 12
      assert changed.scope_why == "It reads runs now"

      assert {:ok, %Caller{group: "dev", calls_a_minute: 12}} =
               sign_in(ctx.site, ctx.key.__metadata__.token, "dev")
    end
  end

  describe "the hub's first paint" do
    defp section(fun, record, context) do
      assigns = %{record: record, context: Map.merge(%{actor: nil, site_id: nil}, context)}

      fun
      |> render_component(assigns)
      |> LazyHTML.from_fragment()
    end

    defp count_of(html, option),
      do:
        html
        |> LazyHTML.query("[data-testid=hub-servers-view-#{option}]")
        |> LazyHTML.text()
        |> unmarked()

    test "the servers card draws skeleton rows and no count until the facts are read", ctx do
      html = section(&Sections.servers/1, AsyncResult.loading(), %{site_id: ctx.site.id})

      assert html |> LazyHTML.query("[data-testid=hub-servers-skeleton]") |> Enum.count() == 1
      assert html |> LazyHTML.query("[data-testid=hub-server-row]") |> Enum.count() == 0
      assert html |> LazyHTML.query("[data-testid=hub-servers-outside]") |> Enum.count() == 0

      for option <- ~w(all in out), do: refute(count_of(html, option) =~ ~r/\d/)
      refute html |> LazyHTML.text() |> unmarked() =~ "No outside server yet"
    end

    test "the servers card draws its rows and counts once the facts are read", ctx do
      rows = Facts.servers()
      facts = %{server_rows: rows, tools: 9, outside: 2}
      record = AsyncResult.ok(AsyncResult.loading(), facts)
      html = section(&Sections.servers/1, record, %{site_id: ctx.site.id, servers: "in"})

      assert html |> LazyHTML.query("[data-testid=hub-servers-skeleton]") |> Enum.count() == 0

      assert html |> LazyHTML.query("[data-testid=hub-server-row]") |> Enum.count() ==
               length(rows)

      assert count_of(html, "all") =~ to_string(length(rows) + 2)
      assert count_of(html, "in") =~ to_string(length(rows))
      assert count_of(html, "out") =~ "2"
    end

    test "the MCP cards and Automation's tools draw skeletons until the facts are read", ctx do
      groups = section(&Sections.mcps/1, AsyncResult.loading(), %{site_id: ctx.site.id})
      assert groups |> LazyHTML.query("[data-testid=hub-groups-skeleton]") |> Enum.count() == 1

      tools = section(&Sections.workflows/1, AsyncResult.loading(), %{site_id: ctx.site.id})
      assert tools |> LazyHTML.query("[data-testid=hub-workflows-skeleton]") |> Enum.count() == 2

      down = section(&Sections.down/1, AsyncResult.loading(), %{site_id: ctx.site.id})
      assert down |> LazyHTML.query("[data-testid=hub-down]") |> Enum.count() == 0
    end
  end

  describe "the tool count" do
    setup do
      :ok =
        plug_in(MishkaCmsCore.Agent.Operation.event(), MishkaAutomation.Test.Hooks.HubOperations)

      :ok =
        plug_in(MishkaCmsCore.Agent.Operation.event(), MishkaAutomation.Test.Hooks.UncallableTool)

      :ok = plug_in("hub:tools", MishkaAutomation.Test.Hooks.HubTools)
    end

    defp counted(text) do
      [_whole, tools, sources] =
        Regex.run(~r/(\d+) of them, from (\d+) sources/, MishkaCmsCore.Test.Text.unmarked(text))

      {String.to_integer(tools), String.to_integer(sources)}
    end

    test "the MCP cards say whose tools they count: the site's, or every site's on All sites",
         ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      render_async(view)
      assert has_element?(view, "[data-testid=hub-groups-scope][data-scope=site]", "this site")

      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn)
      render_async(view)

      assert has_element?(
               view,
               "[data-testid=hub-groups-scope][data-scope=all]",
               "at least one site"
             )
    end

    test "on All sites the card, a built-in MCP's page and the server row count the same tools",
         ctx do
      [off | _rest] =
        Catalog.tools()
        |> Enum.filter(&(&1.source == "Mishka CMS" and &1.risk != :person))
        |> Enum.map(& &1.name)

      snapshot = MishkaCmsCore.Runtime.States.SettingsState.snapshot()
      on_exit(fn -> MishkaCmsCore.Runtime.States.SettingsState.restore(snapshot) end)
      {:ok, _set} = StandIns.set_tool(ctx.master, nil, Tools.of(off), false)

      {:ok, %{groups: groups, server_rows: rows}} =
        Facts.read(ctx.master, nil, "http://localhost")

      {:ok, page} = McpPage.read(ctx.master, "all")
      names = Enum.map(page.tools, & &1.name)
      card = Enum.find(groups, &(&1.key == "all"))
      row = Enum.find(rows, &(&1.key == "Mishka CMS"))

      refute off in names
      assert card.tools == length(page.tools)
      assert row.tools == Enum.count(page.tools, &(&1.source == "Mishka CMS"))
      assert row.off >= 1
    end

    test "a tool whose input schema never builds leaves the page, its MCP cards and tools/list whole",
         ctx do
      before = Application.get_env(:mishka_automation, :hub_schema_timeout)
      Application.put_env(:mishka_automation, :hub_schema_timeout, 100)

      on_exit(fn ->
        if before,
          do: Application.put_env(:mishka_automation, :hub_schema_timeout, before),
          else: Application.delete_env(:mishka_automation, :hub_schema_timeout)
      end)

      :ok = plug_in("hub:tools", MishkaAutomation.Test.Hooks.HubStuckTools)
      budget(10_000_000)
      key = hub_key!(ctx, name: "editor", group: "content", read_only: false)

      ExUnit.CaptureLog.capture_log(fn ->
        assert {:ok, %{groups: groups}} =
                 Facts.read(ctx.site_admin, ctx.site.id, "http://localhost")

        assert %{mode: :full, tools: tools} = Enum.find(groups, &(&1.key == "content"))
        assert tools > 0
      end)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      assert has_element?(view, "[data-testid=hub-group-content]")
      assert has_element?(view, "[data-testid=hub-number-tools]")

      {200, %{"tools" => listed}} =
        build_conn_for_host()
        |> MishkaAutomation.Test.Hub.call_hub(key.__metadata__.token, "content", "tools/list")
        |> MishkaAutomation.Test.Hub.hub_answer()

      names = Enum.map(listed, & &1["name"])
      assert "hub_test__project__read" in names
      refute "hub_test-stuck_notes" in names
    end

    test "a full group's card says Full list while tools/list hands the same person every tool, and Search past the budget",
         ctx do
      budget(10_000_000)
      key = hub_key!(ctx, name: "editor", group: "content", read_only: false)

      wire =
        build_conn_for_host()
        |> MishkaAutomation.Test.Hub.call_hub(key.__metadata__.token, "content", "tools/list")
        |> MishkaAutomation.Test.Hub.hub_answer()
        |> then(fn {200, %{"tools" => tools}} -> tools end)
        |> Enum.reject(
          &(&1["name"] in ~w(call_tool decision_add_line decision_status decision_take_back describe_tool find_tools lua_docs lua_eval))
        )

      assert wire != []

      {:ok, %{groups: groups}} = Facts.read(ctx.site_admin, ctx.site.id, "http://localhost")
      content = Enum.find(groups, &(&1.key == "content"))

      assert content.mode == :full
      refute Map.has_key?(content, :tokens)

      budget(1)
      {:ok, %{groups: groups}} = Facts.read(ctx.site_admin, ctx.site.id, "http://localhost")
      assert %{mode: :search} = Enum.find(groups, &(&1.key == "content"))
    end

    @tag :capture_log
    test "a tool the hub left out is counted with why on its server row and in the Library",
         ctx do
      before = Application.get_env(:mishka_automation, :hub_schema_timeout)
      Application.put_env(:mishka_automation, :hub_schema_timeout, 100)

      on_exit(fn ->
        if before,
          do: Application.put_env(:mishka_automation, :hub_schema_timeout, before),
          else: Application.delete_env(:mishka_automation, :hub_schema_timeout)
      end)

      :ok = plug_in("hub:tools", MishkaAutomation.Test.Hooks.HubStuckTools)

      assert [%{source: source}] =
               Enum.filter(Catalog.dropped(), &(&1.name == "hub_test.stuck_notes"))

      {:ok, hub, _html} = open_hub(ctx.master_conn)
      row = ~s([data-testid=hub-server-row][data-server="#{source}"])
      assert text_of(hub, row <> " [data-testid=hub-server-dropped]") =~ "1 left out"

      {:ok, library, _html} = live(ctx.master_conn, "/admin/dashboard/automation/library")
      render_async(library)
      said = text_of(library, "[data-testid=library-tools-dropped]")
      assert said =~ "hub_test.stuck_notes"
      assert said =~ "input schema"
    end

    test "the hub and the Library count the same tools that can be called, from the same sources",
         ctx do
      {:ok, hub, _html} = open_hub(ctx.master_conn)
      card = hub |> element("[data-testid=hub-number-tools]") |> render()
      link = hub |> element("[data-testid=hub-servers-all-tools]") |> render()
      [_whole, value] = Regex.run(~r/mk-tick[^>]*>\s*(\d+)/, card)

      [_whole, sources] =
        Regex.run(~r/from (\d+) sources/, MishkaCmsCore.Test.Text.unmarked(card))

      {:ok, library, _html} = live(ctx.master_conn, "/admin/dashboard/automation/library")
      render_async(library)
      sub = library |> element("[data-testid=library-tools-sub]") |> render()

      assert counted(sub) == {String.to_integer(value), String.to_integer(sources)}
      assert MishkaCmsCore.Test.Text.unmarked(link) =~ "All #{value} tools"

      uncallable =
        library |> element("[data-testid=library-tools-uncallable]") |> render()

      assert MishkaCmsCore.Test.Text.unmarked(uncallable) =~ ~r/\d+ more an extension declares/

      {:ok, found, _html} =
        live(ctx.master_conn, "/admin/dashboard/automation/library?q=automation_test%3Anothing")

      render_async(found)

      refute has_element?(
               found,
               ~s([data-testid=library-tool][data-name="automation_test:nothing:run"])
             )

      {:ok, found, _html} =
        live(ctx.master_conn, "/admin/dashboard/automation/library?q=hub_test.my_projects")

      render_async(found)
      assert has_element?(found, ~s([data-testid=library-tool][data-name="hub_test.my_projects"]))
    end
  end

  describe "what one client may call" do
    setup do
      :ok =
        plug_in(MishkaCmsCore.Agent.Operation.event(), MishkaAutomation.Test.Hooks.HubOperations)

      :ok
    end

    test "a read-only key lists only what reads; a key that may change things lists more", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "tools")
      refute has_element?(view, "[data-testid=hub-client-tool][data-risk=change]")

      # The CMS's derived reads fill the first pages (ADR 0026): the test's tools are found by name.
      view |> form("[data-testid=hub-client-tools] form") |> render_change(%{"q" => "hub_test"})

      assert has_element?(view, "[data-testid=hub-client-tool]", "hub_test:project:read")
      assert has_element?(view, "[data-testid=hub-client-tools-count]", "read only")

      # Every read of the CMS is more than a list in full holds, so the key's client searches
      # them and the page draws no wire name (#201).
      refute has_element?(view, "[data-testid=hub-tool-wire]")

      writer =
        hub_key!(ctx,
          actor: ctx.master,
          name: "writer",
          group: "all",
          read_only: false,
          user_id: ctx.site_admin.id
        )

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, writer, tab: "tools")
      render_async(view)
      refute has_element?(view, "[data-testid=hub-tool-wire]")
      view |> form("[data-testid=hub-client-tools] form") |> render_change(%{"q" => "hub_test"})

      assert has_element?(
               view,
               "[data-testid=hub-client-tool][data-risk=change]",
               "hub_test:project:create"
             )

      view
      |> form("[data-testid=hub-client-tools] form")
      |> render_change(%{"q" => "zzzz-qqqq"})

      assert has_element?(view, "[data-testid=hub-client-tools-none]", "zzzz-qqqq")
    end

    test "a tool the site turns off while the tab is open leaves its list at once", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "tools")
      view |> form("[data-testid=hub-client-tools] form") |> render_change(%{"q" => "hub_test"})
      assert has_element?(view, "[data-testid=hub-client-tool]", "hub_test:project:read")

      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      {:ok, _} =
        StandIns.set_tool(admin, ctx.site.id, Tools.of("hub_test:project:read"), false)

      render(view)
      render_async(view)
      refute has_element?(view, "[data-testid=hub-client-tool]", "hub_test:project:read")
    end

    test "a key that acts as a master lists what the door lets it call, for a master and a site admin",
         ctx do
      key =
        hub_key!(ctx, actor: ctx.master, name: "master-key", group: "all", read_only: false)

      assert {:ok, %Caller{client_id: id} = caller} =
               sign_in(ctx.site, key.__metadata__.token, "all")

      assert id == key.id
      expected = caller |> Catalog.for("all") |> Enum.map(& &1.name)
      assert "hub_test:project:create" in expected

      for conn <- [ctx.master_conn, ctx.site_admin_conn] do
        {:ok, view, _html} = open_hub(conn, :client, key, tab: "tools")

        listed =
          view
          |> element("[data-testid=hub-client-tools]")
          |> render()
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("[data-testid=hub-client-tool] [data-role=key]")
          |> Enum.map(&String.trim(LazyHTML.text(&1)))

        assert has_element?(
                 view,
                 "[data-testid=hub-client-tools-count]",
                 "#{length(expected)} tools"
               )

        refute listed == []
        assert listed -- expected == []
      end
    end

    test "a revoked key may call nothing", ctx do
      {:ok, _revoked} =
        ctx.key
        |> Ash.Changeset.for_update(:revoke, %{why: "gone"},
          actor: ctx.site_admin,
          tenant: ctx.site.id
        )
        |> Ash.update()

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "tools")
      assert has_element?(view, "[data-testid=hub-client-tools-none]")
      refute has_element?(view, "[data-testid=hub-client-tool]")
    end
  end

  describe "one tool" do
    setup do
      :ok =
        plug_in(MishkaCmsCore.Agent.Operation.event(), MishkaAutomation.Test.Hooks.HubOperations)

      :ok
    end

    test "its third way and On the MCP hub name the groups that hold it, and count its calls",
         ctx do
      budget(10_000_000)
      Call.run(caller(ctx.key, ctx.site_admin), "hub_test:project:read", %{})

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :tool, "hub_test:project:read")

      assert has_element?(
               view,
               "[data-testid=tool-ways]",
               hub_address(ctx.site, "all")
             )

      assert has_element?(
               view,
               "[data-testid=tool-ways]",
               hub_address(ctx.site, "read")
             )

      assert has_element?(view, "[data-testid=tool-hub-group][data-key=read]")
      refute has_element?(view, "[data-testid=tool-hub-group][data-key=account]")

      refute has_element?(
               view,
               "[data-testid=tool-hub-group][data-key=read] [data-testid=tool-hub-group-search]"
             )

      assert has_element?(view, "[data-testid=tool-hub-number-calls]", "1")

      assert has_element?(
               view,
               "[data-testid=tool-hub] [data-testid=hub-tool-wire][data-wire=hub_test__project__read]"
             )

      assert has_element?(
               view,
               ~s([data-testid=tool-hub-open][href="/admin/dashboard/automation/hub"])
             )
    end

    test "a group over the full-list budget says search on the tool's page, as an agent gets it",
         ctx do
      budget(1)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :tool, "hub_test:project:read")
      assert has_element?(view, "[data-testid=tool-hub-group][data-key=read]")

      assert has_element?(
               view,
               "[data-testid=tool-hub-group][data-key=read] [data-testid=tool-hub-group-search]",
               "found by search"
             )

      refute has_element?(
               view,
               "[data-testid=tool-hub] [data-testid=hub-tool-wire][data-wire=hub_test__project__read]"
             )

      assert Enum.all?(
               Facts.groups_of("hub_test:project:read", ctx.site.id),
               &(&1.mode == :search)
             )
    end

    test "a change tool is not in the read group; a master on All sites sees every site's calls",
         ctx do
      Call.run(caller(ctx.key, ctx.site_admin), "hub_test:project:update", %{})
      :ok = AdminSite.keep(ctx.master, AdminSite.all())

      {:ok, view, _html} = open_hub(ctx.master_conn, :tool, "hub_test:project:update")
      render_async(view)

      assert has_element?(view, "[data-testid=tool-hub-group][data-key=all]")
      refute has_element?(view, "[data-testid=tool-hub-group][data-key=read]")
      assert has_element?(view, "[data-testid=tool-hub-number-calls]", "1")
    end

    test "its tiles count the hub's calls for the master's picked site, and every site's on All sites",
         ctx do
      Ash.Seed.seed!(HubCall, %{
        site_id: ctx.site.id,
        client_id: ctx.key.id,
        group: "read",
        tool: "hub_test:project:read",
        outcome: :ok,
        ms: 30
      })

      :ok = AdminSite.keep(ctx.master, ctx.site.id)
      {:ok, view, _html} = open_hub(ctx.master_conn, :tool, "hub_test:project:read")
      render_async(view)
      assert text_of(view, "[data-testid=tool-stat-calls]") =~ ~r/Calls today\s*1\D/

      other = create_site!()

      Ash.Seed.seed!(HubCall, %{
        site_id: other.id,
        client_id: ctx.key.id,
        group: "read",
        tool: "hub_test:project:read",
        outcome: :ok,
        ms: 30
      })

      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn, :tool, "hub_test:project:read")
      render_async(view)
      calls = text_of(view, "[data-testid=tool-stat-calls]")
      assert calls =~ ~r/Calls today\s*2\D/
      refute calls =~ "—"
      refute render(view) =~ "Nobody called it in the last day."
    end

    test "a name no extension declares is on no group", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :tool, "nothing:here:at_all")
      assert has_element?(view, "[data-testid=tool-hub-none]")
      refute has_element?(view, "[data-testid=tool-hub-try]")
    end

    test "the hub opened from a tool's Try it has it described, and calls it read only", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :hub, nil, try: "hub_test:project:read")
      assert has_element?(view, "[data-testid=hub-tryout-picked]", "hub_test:project:read")

      assert has_element?(
               view,
               "#hub-part-automation-hub-tryout-q[value='hub_test:project:read']"
             )

      # The page opens at the box: its field takes the focus once, when the facts are drawn.
      [focus] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=hub-tryout-arrived]")
        |> LazyHTML.attribute("phx-mounted")

      assert focus =~ "focus"
      assert focus =~ "#hub-part-automation-hub-tryout-q"

      {:ok, plain, _html} = open_hub(ctx.site_admin_conn)
      refute has_element?(plain, "[data-testid=hub-tryout-arrived]")

      view |> element("[data-testid=hub-tryout-call]") |> render_click()
      assert has_element?(view, "[data-testid=hub-tryout-result]", "answered")

      {:ok, view, _html} =
        open_hub(ctx.site_admin_conn, :hub, nil, try: "hub_test:project:update")

      refute has_element?(view, "[data-testid=hub-tryout-picked]")
    end
  end

  defp clear_key(html) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.trim()
  end
end
