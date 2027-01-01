# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubPageCase do
  @moduledoc """
  The test kit of a section on the MCP hub's pages (#181, #182): an extension that adds a part to
  `automation.hub`, `automation.hub.client`, `automation.hub.server`, `automation.hub.mcp`,
  `automation.tool` or
  `automation.person` on
  `"dashboard:page_parts"` (`MishkaCmsCoreWeb.Live.Admin.PageParts`) draws it in a LiveView test,
  as a master and as a site admin, in a couple of lines:

      defmodule MyExtension.HubSectionTest do
        use MishkaAutomation.Test.HubPageCase,
          endpoint: MyExtension.TestEndpoint,
          plugin: MyExtension.HubSection

        test "my section is on the hub for both", ctx do
          for conn <- [ctx.master_conn, ctx.site_admin_conn] do
            {:ok, _view, html} = open_hub(conn)
            assert html =~ "Orders the agent placed"
          end
        end

        test "my tab is on one client", ctx do
          {:ok, _view, html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "orders")
          assert html =~ "Orders"
        end
      end

  ## What each test gets

  `use` takes `endpoint:` (the project's test endpoint, `MishkaAutomation.TestEndpoint` in
  Automation's own suite) and `plugin:` (the hook to register for each test, or none). The setup
  serves the CMS on `localhost` (`MishkaCmsCore.Test.Admin.serve_localhost!/1`), marks Automation
  installed on that site, registers the plugin, and hands the test:

    * `site`, the site, and `master` with `master_conn`, a master signed in with that site picked;
    * `site_admin` with `site_admin_conn`, an admin of the site who holds the hub's manage area;
    * `key`, an access key of the site made by the site admin through `:issue`
      (`MishkaAutomation.Dev.Generator.hub_key/1`), read only, in the group `read`.

  `hub_key!/2` makes more, through the same generator.

  ## Opening a page

  `open_hub/2,3,4` opens a hub page and waits until it is done with what it reads off its first
  paint, its own reads and those of the gervaz tables inside them
  (`MishkaAutomation.Test.Case.settled/1`), so the test asserts on what a person sees, never on a
  skeleton:

    * `open_hub(conn)` or `open_hub(conn, :hub)`: the MCP hub;
    * `open_hub(conn, :clients)`: its list of every client (`state: "connected"`, `q: "ci"`);
    * `open_hub(conn, :client, client)`: one client (a `MishkaAutomation.HubClient` or its id);
    * `open_hub(conn, :tool, name)`: one tool of the Library (`"blog:blog_post:read"`).

    * `open_hub(conn, :server, server)`: one outside server (a `MishkaAutomation.HubServer` or its
      id, #183); `MishkaAutomation.Test.OutsideServer` starts a real one to add.
    * `open_hub(conn, :site_server, "Mishka Blog")`: one inside server, by its key
      (`t:MishkaAutomation.Hub.Page.Facts.server/0`).
    * `open_hub(conn, :mcp, mcp)`: one MCP (#188), built in by its key (`"read"`) or made (a
      `MishkaAutomation.HubMcp` or its key; `site:` names the site for a master on All sites).
    * `open_hub(conn, :person, user)`: one person of People (an account or its id), whose
      "Agent access" tab is `tab: "automation.person.agent_access"`.

  `opts` add to the address (`tab: "calls"`, `state: "revoked"`).

  After a press, `settled(view)` waits for the page the same way; `settled/2` waits for what a change
  made elsewhere brings to the open pages.

  Assert on what the section says and does (its words, a link's address, an event's answer), not
  on its exact markup: the hub's own sections change their look without changing their words.

  ## Speed

  A page test serves `localhost`, which the node caches, so a module that uses this case runs on
  its own (`async: false`); every test makes its own rows inside its sandbox, and nothing sleeps.
  """

  use ExUnit.CaseTemplate

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.Case
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Test.{Admin, Factory}
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @admin [
    "admin:dashboard:automation:hub",
    "admin:dashboard:automation:hub:keys",
    "admin:dashboard:automation:hub:manage",
    "admin:dashboard:automation:project",
    "admin:dashboard:automation:library"
  ]

  using opts do
    quote do
      use MishkaAutomation.Test.Case, async: false

      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import MishkaCmsCore.Test.Admin

      import MishkaAutomation.Test.HubPageCase,
        only: [hub_key!: 1, hub_key!: 2, hub_address: 2, settled: 2, show_all: 2]

      @endpoint Keyword.get(unquote(opts), :endpoint, MishkaAutomation.TestEndpoint)
      @hub_page_plugin Keyword.get(unquote(opts), :plugin)

      setup :serve_localhost!

      setup context do
        MishkaAutomation.Test.HubPageCase.setup_hub(context, @hub_page_plugin)
      end

      defp open_hub(conn, page \\ :hub, subject \\ nil, opts \\ []) do
        {:ok, view, _html} =
          live(conn, MishkaAutomation.Test.HubPageCase.path(page, subject, opts))

        {:ok, view, view |> settled() |> render()}
      end
    end
  end

  @doc "The permissions the case's site admin holds: the hub with its keys and manage area, projects and the Library."
  @spec admin_permissions() :: [String.t()]
  def admin_permissions, do: @admin

  @doc false
  @spec setup_hub(map(), module() | nil) :: map()
  def setup_hub(%{site: site}, plugin) do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    plugged(plugin)

    master = Admin.create_admin("hub-master-#{System.unique_integer([:positive])}@example.com")
    AdminSite.keep(master, site.id)
    master_conn = Admin.log_in(Admin.build_conn_for_host(), master)

    site_admin = Factory.create_user_with_permissions!(@admin, site_id: site.id)
    site_admin_conn = Admin.log_in(Admin.build_conn_for_host(), site_admin)

    key =
      Generator.generate(Generator.hub_key(name: "ci-read", actor: site_admin, tenant: site.id))

    %{
      master: master,
      master_conn: master_conn,
      site_admin: site_admin,
      site_admin_conn: site_admin_conn,
      key: key
    }
  end

  defp plugged(nil), do: :ok

  defp plugged(plugin),
    do: :ok = Case.plug_in("dashboard:page_parts", plugin)

  @doc """
  One more access key of the context's site, made by the site admin (or `actor:`) through `:issue`
  (a master's `:master_issue`): `attrs` are its input (`name:`, `group:`, `user_id:`, and
  `read_only:` for a master).
  """
  @spec hub_key!(map(), keyword()) :: struct()
  def hub_key!(%{site: site, site_admin: site_admin}, attrs \\ []) do
    {actor, input} = Keyword.pop(attrs, :actor, site_admin)
    Generator.generate(Generator.hub_key(input ++ [actor: actor, tenant: site.id]))
  end

  @doc """
  Runs `fun` and waits until every open page of `views` (one view, or a list of them) read again
  what the change asked for, and are done with it (`MishkaAutomation.Test.Case.settled/1`); answers
  what `fun` answered.

      settled(view, fn -> Call.run(caller, "blog:blog_post:read", %{}) end)
  """
  @spec settled(struct() | [struct()], (-> result)) :: result when result: term()
  def settled(views, fun) do
    ref = Case.watch_telemetry([LivePage.settled_event()])
    result = fun.()

    for view <- List.wrap(views) do
      assert_receive {_event, ^ref, _measurements, _metadata}
      Case.settled(view)
    end

    result
  end

  @doc """
  Presses Show more of the box `box` ("see", "change" or "person") of the hub card "What an
  agent may do" until it shows every row, and answers the page's HTML: a list shows its first
  rows only (`MishkaAutomationWeb.Hub.Sections.workflows/1`).
  """
  @spec show_all(struct(), String.t()) :: String.t()
  def show_all(view, box) do
    more = "[data-testid=hub-agent-shown][data-box=#{box}] [data-testid=hub-agent-more]"

    case Phoenix.LiveViewTest.has_element?(view, more) do
      true ->
        view |> Phoenix.LiveViewTest.element(more) |> Phoenix.LiveViewTest.render_click()
        show_all(view, box)

      false ->
        Phoenix.LiveViewTest.render(view)
    end
  end

  @doc """
  The hub address of the group `path` on `site` (a site or its id), on the site's own host, as
  the pages show it (`MishkaAutomation.Hub.Page.Facts.origin/1`).
  """
  @spec hub_address(map() | String.t(), String.t()) :: String.t()
  def hub_address(%{id: site_id}, path), do: hub_address(site_id, path)

  def hub_address(site_id, path),
    do:
      site_id
      |> MishkaAutomation.Hub.Page.Facts.origin()
      |> MishkaAutomation.Hub.Page.Facts.address(path)

  @doc """
  The address of the hub page `page` (`:hub` or `:clients`, `:client`, `:server` or `:person` with a
  row or its id, `:site_server` with its key, `:mcp` with an MCP or its key, `:tool` with a tool's
  name), with `opts` in its query; see the moduledoc.
  """
  @spec path(atom(), term(), keyword()) :: String.t()
  def path(page, subject \\ nil, opts \\ [])
  def path(:hub, _subject, opts), do: Routes.hub_path(opts)
  def path(:clients, _subject, opts), do: Routes.hub_clients_path(opts)
  def path(:client, %{id: id}, opts), do: path(:client, id, opts)
  def path(:client, id, opts) when is_binary(id), do: query(Routes.hub_client_path(id), opts)
  def path(:tool, name, opts) when is_binary(name), do: query(Routes.tool_path(name), opts)

  def path(:person, %{id: id}, opts), do: path(:person, id, opts)
  def path(:person, id, opts) when is_binary(id), do: query(Routes.person_path(id), opts)

  def path(:mcp, %{key: key}, opts), do: path(:mcp, key, opts)
  def path(:mcp, key, opts) when is_binary(key), do: Routes.hub_mcp_path(key, opts)

  def path(:site_server, key, opts), do: query(Routes.hub_site_server_path(key), opts)
  def path(:server, %{id: id}, opts), do: path(:server, id, opts)
  def path(:server, id, opts) when is_binary(id), do: query(Routes.hub_server_path(id), opts)

  defp query(path, []), do: path
  defp query(path, opts), do: path <> "?" <> URI.encode_query(opts)
end
