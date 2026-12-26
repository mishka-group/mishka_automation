# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubPageNumbersTest do
  @moduledoc """
  The hub pages draw only what the database holds (#199): an MCP's Tools tab counts each tool's
  calls today and its People tab each person's, a client says how many tools it sees, an
  unreachable server how many workflow steps call its tools, and a master on All sites sees every
  site's numbers together; for a site admin and a master.
  """
  use MishkaAutomation.Test.HubPageCase

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Hub.{Catalog, Numbers}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.{HubCall, HubServer}
  alias MishkaAutomation.Test.Hub
  alias MishkaCmsCore.Accounts.AdminSite

  defp call!(site_id, attrs) do
    Ash.Seed.seed!(
      HubCall,
      Map.merge(
        %{site_id: site_id, group: "dev", tool: "workflows.read", outcome: :ok},
        Map.new(attrs)
      )
    )
  end

  defp tool_calls(view, tool) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(
      ~s([data-testid=hub-mcp-tool][data-tool="#{tool}"] [data-testid=hub-mcp-tool-calls])
    )
    |> LazyHTML.attribute("data-calls")
  end

  defp page_with(view, tool) do
    case has_element?(view, ~s([data-testid=hub-mcp-tool][data-tool="#{tool}"])) do
      true ->
        render_async(view)
        view

      false ->
        view |> element("[data-testid=hub-mcp-tools-next]:not([disabled])") |> render_click()
        page_with(view, tool)
    end
  end

  test "an MCP's Tools tab counts each tool's calls today on its site, and on All sites every site's",
       ctx do
    other = create_site!()
    call!(ctx.site.id, tool: "workflows.read")
    call!(ctx.site.id, tool: "workflows.read")
    call!(ctx.site.id, tool: "workflows.read", group: "read")
    call!(other.id, tool: "workflows.read")

    for conn <- [ctx.site_admin_conn, ctx.master_conn],
        {tool, calls} <- [{"workflows.read", ["2"]}, {"runs.read", ["0"]}] do
      {:ok, view, _html} = open_hub(conn, :mcp, "dev")
      assert view |> page_with(tool) |> tool_calls(tool) == calls
    end

    :ok = AdminSite.keep(ctx.master, AdminSite.all())
    {:ok, view, _html} = open_hub(ctx.master_conn, :mcp, "dev")
    assert view |> page_with("workflows.read") |> tool_calls("workflows.read") == ["3"]
  end

  test "a made MCP's People tab counts each listed person's calls on it today", ctx do
    mcp =
      Hub.hub_mcp!(
        key: "shop",
        name: "Shop helper",
        access: :people,
        tools: ["workflows.read"],
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )

    Hub.hub_mcp_person!(mcp, ctx.site_admin, actor: ctx.site_admin)
    call!(ctx.site.id, group: "shop", user_id: ctx.site_admin.id)
    call!(ctx.site.id, group: "shop", user_id: ctx.site_admin.id)
    call!(ctx.site.id, group: "dev", user_id: ctx.site_admin.id)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp, tab: "people")
    render_async(view)

    assert has_element?(
             view,
             ~s([data-testid=hub-mcp-person][data-user="#{ctx.site_admin.id}"] [data-testid=hub-mcp-person-calls][data-calls="2"])
           )
  end

  test "a master's key counts its tools of all a master may see, whoever reads its page", ctx do
    key = Hub.hub_key!(name: "of-a-master", group: "all", actor: ctx.master, tenant: ctx.site.id)
    %{sees: sees, listed: nil} = Facts.tools_held(key)
    all = length(Catalog.site_tools(ctx.site.id, ctx.master))
    assert sees <= all and all > length(Catalog.site_tools(ctx.site.id, ctx.site_admin))

    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      {:ok, view, _html} = open_hub(conn, :client, key)
      tile = view |> element("[data-testid=hub-client-number-sees]") |> render() |> unmarked()
      assert tile =~ "of #{all} on the hub"
    end
  end

  test "a client says how many tools it sees on its next call", ctx do
    seen = Facts.tools_seen(ctx.key)

    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      {:ok, view, _html} = open_hub(conn, :client, ctx.key)
      assert has_element?(view, "[data-testid=hub-client-number-sees]", to_string(seen))
    end

    Ash.Seed.update!(ctx.key, %{revoked_at: DateTime.utc_now()})
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)
    assert has_element?(view, "[data-testid=hub-client-number-sees]", "it cannot connect now")
  end

  test "an unreachable server's banners, on its page and the hub's, count the steps that call it",
       ctx do
    project =
      MishkaAutomation.Test.Factory.create_project!(%{name: "Ops"},
        actor: ctx.master,
        tenant: ctx.site.id
      )

    draft = %{
      "meta" => %{"name" => "Uses the tracker"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "find",
          "group" => "g",
          "type" => "cms.tool_call",
          "name" => "Find",
          "settings" => %{"tool" => "outside:tracker:list", "args" => %{}}
        }
      ]
    }

    MishkaAutomation.Test.Factory.create_workflow!(%{project_id: project.id, draft: draft},
      actor: ctx.master,
      tenant: ctx.site.id
    )

    down =
      Ash.Seed.seed!(HubServer, %{
        site_id: ctx.site.id,
        name: "Tracker",
        url: "https://tracker.example.com/mcp",
        auth: "oauth",
        prefix: "tracker",
        health: :unreachable,
        failures: 3,
        retry_at: ~U[2026-12-26 14:32:10.000000Z],
        tools: [%{"name" => "list"}]
      })

    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      {:ok, view, _html} = open_hub(conn, :server, down)
      assert has_element?(view, "[data-testid=hub-server-waiting][data-steps='1']")

      assert has_element?(
               view,
               "[data-testid=hub-server-next-check]",
               words("The hub asks it again at 14:32 UTC")
             )

      assert has_element?(
               view,
               "[data-testid=hub-server-next-check]",
               words("A call of its tools asks it sooner, once every 60 seconds at most.")
             )

      {:ok, hub, _html} = open_hub(conn, :hub)
      render_async(hub)

      assert has_element?(
               hub,
               "[data-testid=hub-down-banner] [data-testid=hub-down-waiting][data-steps='1']",
               "calls its tools and fails until it answers"
             )
    end
  end

  describe "a master on All sites" do
    setup ctx do
      other = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      call!(ctx.site.id, tool: "workflows.read")
      call!(ctx.site.id, tool: "workflows.read", outcome: :refused)
      call!(other.id, tool: "workflows.read")
      %{other: other}
    end

    test "counts every site's calls at once, a site its own, and a site admin only its own",
         ctx do
      assert {:ok, %{calls: all}} = ctx.master |> Numbers.scope(nil) |> Numbers.of()
      assert {:ok, %{calls: here}} = ctx.master |> Numbers.scope(ctx.site.id) |> Numbers.of()
      assert {:ok, %{calls: ^here}} = ctx.site_admin |> Numbers.scope(ctx.site.id) |> Numbers.of()
      assert here == 2 and all >= here + 1

      assert {:ok, %{"dev" => %{calls: dev_all}}} =
               ctx.master |> Numbers.scope(nil) |> Numbers.by_group(["dev"])

      assert {:ok, %{"dev" => %{calls: 2}}} =
               ctx.site_admin |> Numbers.scope(ctx.site.id) |> Numbers.by_group(["dev"])

      assert dev_all >= 3
      assert Numbers.scope(ctx.site_admin, nil) == nil
    end

    test "the every-site read refuses anyone but a master", ctx do
      for resource <- [HubCall, MishkaAutomation.HubClient] do
        assert {:ok, _rows} =
                 resource
                 |> Ash.Query.for_read(:master_numbers, %{}, actor: ctx.master)
                 |> Ash.read()

        assert {:error, _refused} =
                 resource
                 |> Ash.Query.for_read(:master_numbers, %{}, actor: ctx.site_admin)
                 |> Ash.read()
      end
    end

    test "the hub page shows every site's calls, no Pick a site, and the cards count them", ctx do
      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, hub, _html} = open_hub(ctx.master_conn)
      render_async(hub)

      refute has_element?(hub, "[data-testid=hub-number-calls]", "—")
      refute has_element?(hub, "[data-testid=hub-group-pick-site]")
      assert has_element?(hub, "[data-testid=hub-group-dev] [data-testid=hub-group-numbers]")

      {:ok, %{calls: all}} = ctx.master |> Numbers.scope(nil) |> Numbers.of()
      assert has_element?(hub, "[data-testid=hub-number-calls]", to_string(all))

      {:ok, site_hub, _html} = open_hub(ctx.site_admin_conn)
      render_async(site_hub)
      assert has_element?(site_hub, "[data-testid=hub-number-calls]", "2")
    end

    test "the tool count is what at least one site offers: a tool one site blocks still counts",
         ctx do
      {:ok, _rule} =
        MishkaAutomation.Hub.Rules.add(ctx.site_admin, ctx.site.id, %{
          tool: "workflows.draft",
          cap: :never
        })

      {:ok, %{tools: here}} = Facts.read(ctx.site_admin, ctx.site.id, "http://localhost")
      {:ok, %{tools: every}} = Facts.read(ctx.master, nil, "http://localhost")

      assert every > here
      assert every <= length(MishkaAutomation.Hub.Catalog.tools())
    end
  end
end
