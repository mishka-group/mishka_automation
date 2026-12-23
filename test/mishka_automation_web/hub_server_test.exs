# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubServerTest do
  @moduledoc """
  The MCP hub's address (#174, #185): with a live key of the site and the group, an agent on a
  search group lists the eight fixed tools, finds a tool, reads its arguments, calls it as its
  person and looks at a call that asked first; on a full group it lists its person's own tools
  beside them and calls one by its name. The sign-in cases run on both kinds of group: any other
  key is a 401 that points at the resource's metadata and names the group's scope, a site
  without Automation a 404, too many failed sign-ins a 429, and a foreign Origin a 403.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Hub.Auth
  alias MishkaAutomation.{HubCall, HubClient, HubServer, Project, Scope}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaAutomation.Test.OutsideServer
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Settings

  @area "admin:dashboard:automation:project"

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    staff =
      create_user_with_permissions!(
        [@area, "admin:dashboard:automation:hub:keys", "admin:dashboard:automation:decision"],
        site_id: site.id
      )

    master = create_user_with_permissions!(["*"])

    searcher =
      HubClient
      |> Ash.Changeset.for_create(
        :master_issue,
        %{site_id: site.id, name: "finder", group: "all", read_only: false, user_id: staff.id},
        actor: master
      )
      |> Ash.create!()

    writer =
      HubClient
      |> Ash.Changeset.for_create(
        :master_issue,
        %{site_id: site.id, name: "claude", group: "dev", read_only: false, user_id: staff.id},
        actor: master
      )
      |> Ash.create!()

    %{staff: staff, master: master, key: writer, searcher: searcher}
  end

  defp key!(user, site, group) do
    HubClient
    |> Ash.Changeset.for_create(
      :issue,
      %{name: "claude-#{System.unique_integer([:positive])}", group: group},
      actor: user,
      tenant: site.id
    )
    |> Ash.create!()
  end

  defp mcp(key, body) when is_map(body), do: mcp(key, "/mcp/all", body)

  defp mcp(key, path, body, conn \\ build_conn_for_host()) do
    conn =
      conn
      |> put_req_header("content-type", "application/json")
      |> put_req_header("accept", "application/json, text/event-stream")
      |> put_req_header("mcp-protocol-version", "2025-06-18")

    conn =
      case key do
        nil ->
          conn

        %{__metadata__: %{token: token}} ->
          put_req_header(conn, "authorization", "Bearer " <> token)
      end

    post(conn, path, Jason.encode!(body))
  end

  defp rpc(method, params \\ %{}),
    do: %{"jsonrpc" => "2.0", "id" => 1, "method" => method, "params" => params}

  defp tool(name, input),
    do: rpc("tools/call", %{"name" => name, "arguments" => %{"input" => input}})

  defp result(conn) do
    body = response(conn, 200)

    body
    |> String.split("\n")
    |> Enum.find_value(body, fn
      "data: " <> json -> json
      _line -> nil
    end)
    |> Jason.decode!()
    |> Map.fetch!("result")
  end

  defp answer(conn) do
    %{"content" => [%{"text" => text} | _rest]} = result(conn)
    Jason.decode!(text)
  end

  describe "a search group" do
    test "lists the eight fixed tools and no other", ctx do
      names =
        ctx.searcher
        |> mcp(rpc("tools/list"))
        |> result()
        |> Map.fetch!("tools")
        |> Enum.map(& &1["name"])

      assert Enum.sort(names) ==
               ~w(call_tool decision_add_line decision_status decision_take_back describe_tool find_tools lua_docs lua_eval)
    end

    test "finds a tool, reads its arguments and calls it as the key's person", ctx do
      assert %{"status" => "ok", "tools" => tools} =
               ctx.searcher |> mcp(tool("find_tools", %{"text" => "create project"})) |> answer()

      assert "hub_test:project:create" in Enum.map(tools, & &1["name"])

      assert %{"status" => "ok", "arguments" => schema} =
               ctx.searcher
               |> mcp(tool("describe_tool", %{"name" => "hub_test:project:create"}))
               |> answer()

      assert inspect(schema) =~ "name"

      assert %{"status" => "ok", "result" => %{"name" => "From Claude"}} =
               ctx.searcher
               |> mcp(
                 tool("call_tool", %{
                   "name" => "hub_test:project:create",
                   "arguments" => %{"input" => %{"name" => "From Claude"}}
                 })
               )
               |> answer()

      assert [%{name: "From Claude"}] = Ash.read!(Project, authorize?: false, tenant: ctx.site.id)
    end

    test "a tool that asks first answers asked, and decision_status says it waits", ctx do
      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      {:ok, _} =
        StandIns.set_tool_policy(admin, ctx.site.id, Tools.of("hub_test:project:create"), :ask)

      assert %{"status" => "asked", "call" => call} =
               ctx.searcher
               |> mcp(
                 tool("call_tool", %{
                   "name" => "hub_test:project:create",
                   "arguments" => %{"input" => %{"name" => "Later"}}
                 })
               )
               |> answer()

      assert %{"status" => "asked"} =
               ctx.searcher |> mcp(tool("decision_status", %{"call" => call})) |> answer()

      assert %{"errors" => [%{"code" => "call_not_found", "message" => message}]} =
               ctx.searcher
               |> mcp(tool("decision_status", %{"call" => Ecto.UUID.generate()}))
               |> answer()

      refute message =~ "find_tools"

      assert Ash.read!(Project, authorize?: false, tenant: ctx.site.id) == []
    end

    test "every fixed tool counts against the key's calls a minute: a loop of finds or looks waits too",
         ctx do
      looping =
        HubClient
        |> Ash.Changeset.for_create(:issue, %{name: "loop", group: "all", calls_a_minute: 3},
          actor: ctx.staff,
          tenant: ctx.site.id
        )
        |> Ash.create!()

      for _find <- 1..3 do
        assert %{"status" => "ok"} =
                 looping |> mcp(tool("find_tools", %{"text" => "project"})) |> answer()
      end

      for request <- [
            tool("find_tools", %{"text" => "project"}),
            tool("describe_tool", %{"name" => "hub_test:project:create"}),
            tool("decision_status", %{"call" => Ecto.UUID.generate()}),
            tool("lua_docs", %{})
          ] do
        assert %{"class" => "forbidden", "errors" => [%{"code" => "slow_down", "wait_ms" => ms}]} =
                 looping |> mcp(request) |> answer()

        assert ms in 1..60_000
      end
    end
  end

  for {mode, group, other_group} <- [{"search", "all", "dev"}, {"full", "dev", "all"}] do
    @group group
    @other_group other_group

    describe "signing in to a #{mode} group" do
      test "no key, a revoked key and a key of another group are 401 with the metadata's address",
           ctx do
        revoked =
          ctx.staff
          |> key!(ctx.site, @group)
          |> Ash.Changeset.for_update(:revoke, %{why: "gone"},
            actor: ctx.staff,
            tenant: ctx.site.id
          )
          |> Ash.update!()
          |> Map.put(:__metadata__, %{token: ctx.key.__metadata__.token <> "x"})

        elsewhere = key!(ctx.staff, ctx.site, @other_group)

        for {key, error} <- [
              {nil, ""},
              {revoked, ~s(error="invalid_token", )},
              {elsewhere, ~s(error="invalid_token", )}
            ] do
          conn = mcp(key, "/mcp/" <> @group, rpc("tools/list"))
          assert conn.status == 401

          assert [
                   ~s(Bearer #{error}resource_metadata="http://localhost/.well-known/oauth-protected-resource/mcp/#{@group}", scope="mcp:#{@group}")
                 ] ==
                   get_resp_header(conn, "www-authenticate")
        end
      end

      test "every answer of the door says no-store: a tool's answer, a 401, a 404 and a 405",
           ctx do
        answers = [
          mcp(key!(ctx.staff, ctx.site, @group), "/mcp/" <> @group, rpc("tools/list")),
          mcp(nil, "/mcp/" <> @group, rpc("tools/list")),
          mcp(ctx.key, "/mcp/nowhere", rpc("tools/list")),
          build_conn_for_host() |> get("/mcp/" <> @group)
        ]

        assert Enum.map(answers, & &1.status) == [200, 401, 404, 405]
        for conn <- answers, do: assert(get_resp_header(conn, "cache-control") == ["no-store"])
      end

      test "every refused key gets the very same answer, so none tells which keys exist", ctx do
        other =
          create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)

        cache_site(other)
        :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

        person =
          create_user_with_permissions!([@area, "admin:dashboard:automation:hub:keys"],
            site_id: other.id
          )

        revoked = key!(ctx.staff, ctx.site, @group)

        revoked
        |> Ash.Changeset.for_update(:revoke, %{why: "gone"},
          actor: ctx.staff,
          tenant: ctx.site.id
        )
        |> Ash.update!()

        ended = key!(ctx.staff, ctx.site, @group)
        Ash.Seed.update!(ended, %{ends_at: DateTime.add(DateTime.utc_now(), -1, :second)})

        tokens = [
          "mhub_" <> String.duplicate("A", 43),
          "mhub_short",
          "not-a-key",
          "a.b.c",
          revoked.__metadata__.token,
          ended.__metadata__.token,
          key!(person, other, @group).__metadata__.token,
          key!(ctx.staff, ctx.site, @other_group).__metadata__.token
        ]

        answers =
          for token <- tokens do
            conn =
              mcp(
                nil,
                "/mcp/" <> @group,
                rpc("tools/list"),
                put_req_header(build_conn_for_host(), "authorization", "Bearer " <> token)
              )

            {conn.status, get_resp_header(conn, "www-authenticate"), conn.resp_body}
          end

        assert [{401, [_challenge], _body}] = Enum.uniq(answers)
      end

      test "a key of another site is 401 on this site's address", _ctx do
        other =
          create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)

        cache_site(other)
        :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

        person =
          create_user_with_permissions!([@area, "admin:dashboard:automation:hub:keys"],
            site_id: other.id
          )

        theirs = key!(person, other, @group)

        assert mcp(theirs, "/mcp/" <> @group, rpc("tools/list")).status == 401

        assert mcp(theirs, "/mcp/" <> @group, rpc("tools/list"), build_conn_for_host(other.host)).status ==
                 200
      end

      test "a group that does not exist is 404", ctx do
        assert mcp(key!(ctx.staff, ctx.site, @group), "/mcp/nowhere", rpc("tools/list")).status ==
                 404
      end

      test "a site with Automation switched off answers 404, the core's own for an off extension",
           ctx do
        key = key!(ctx.staff, ctx.site, @group)
        Settings.put("mishka_automation.active", false, site_id: ctx.site.id)

        assert_error_sent(404, fn -> mcp(key, "/mcp/" <> @group, rpc("tools/list")) end)
      end

      test "too many failed sign-ins from one address are 429 with the time to wait", ctx do
        bad = put_req_header(build_conn_for_host(), "authorization", "Bearer mhub_wrong")

        for _try <- 1..Auth.failures(),
            do: assert(mcp(nil, "/mcp/" <> @group, rpc("tools/list"), bad).status == 401)

        conn = mcp(nil, "/mcp/" <> @group, rpc("tools/list"), bad)
        assert conn.status == 429
        assert [seconds] = get_resp_header(conn, "retry-after")
        assert String.to_integer(seconds) in 1..60

        key = key!(ctx.staff, ctx.site, @group)
        assert mcp(key, "/mcp/" <> @group, rpc("tools/list")).status == 200
      end
    end
  end

  describe "a full group" do
    @fixed ~w(call_tool decision_add_line decision_status decision_take_back describe_tool find_tools lua_docs lua_eval)
    @wire ~r/^[a-zA-Z0-9_-]{1,64}$/

    # The dev group holds every derived tool of Automation, over the page's window: a budget no
    # list reaches keeps these lists whole (the budget itself is `hub_mcp_full_list_test.exs`'s).
    setup do
      before = Application.get_env(:mishka_automation, :hub_full_budget)
      Application.put_env(:mishka_automation, :hub_full_budget, 10_000_000)

      on_exit(fn ->
        if before,
          do: Application.put_env(:mishka_automation, :hub_full_budget, before),
          else: Application.delete_env(:mishka_automation, :hub_full_budget)
      end)
    end

    defp listed(key, path) do
      key
      |> mcp(path, rpc("tools/list"))
      |> result()
      |> Map.fetch!("tools")
      |> Enum.map(& &1["name"])
    end

    defp outside!(site, prefix, tool) do
      Ash.Seed.seed!(HubServer, %{
        site_id: site.id,
        name: prefix,
        url: "https://#{prefix}.example/mcp",
        auth: "none",
        prefix: prefix,
        group: "content",
        health: :healthy,
        tools: [%{"name" => tool, "annotations" => %{"readOnlyHint" => true}}]
      })
    end

    defp revision_2026(conn, method, params, name \\ nil) do
      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> put_req_header("accept", "application/json, text/event-stream")
        |> put_req_header("mcp-protocol-version", "2026-07-28")
        |> put_req_header("mcp-method", method)

      conn = if name, do: put_req_header(conn, "mcp-name", name), else: conn

      meta = %{
        "io.modelcontextprotocol/protocolVersion" => "2026-07-28",
        "io.modelcontextprotocol/clientCapabilities" => %{}
      }

      post(conn, conn.request_path, Jason.encode!(rpc(method, Map.put(params, "_meta", meta))))
    end

    defp with_key(conn, key),
      do: put_req_header(conn, "authorization", "Bearer " <> key.__metadata__.token)

    test "tools/list holds the fixed tools and only the caller's own, each by a name every client takes",
         ctx do
      outside!(ctx.site, "ours", "list_notes")
      :ok = OutsideServer.confirm!("outside:ours:list_notes", ctx.master, ctx.site.id)
      other = create_site!()
      outside!(other, "theirs", "list_secrets")

      mine = key!(ctx.staff, ctx.site, "content")

      master_key =
        HubClient
        |> Ash.Changeset.for_create(
          :master_issue,
          %{site_id: ctx.site.id, name: "editor", group: "content", read_only: false},
          actor: ctx.master
        )
        |> Ash.create!()

      admins = listed(mine, "/mcp/content")
      masters = listed(master_key, "/mcp/content")

      for names <- [admins, masters] do
        assert Enum.all?(@fixed, &(&1 in names))
        assert "hub_test__project__read" in names
        assert "outside__ours__list_notes" in names
        refute Enum.any?(names, &String.contains?(&1, "theirs"))
        assert Enum.all?(names, &Regex.match?(@wire, &1)), inspect(names)
        assert names == Enum.sort(names)
      end

      refute "runtime__page__read" in admins
      assert "runtime__page__read" in masters and "builder__document__apply" in masters
      assert length(masters) > length(admins)
    end

    test "a read-only key lists no tool that changes things; a key that may change lists them",
         ctx do
      reader = key!(ctx.staff, ctx.site, "dev")

      assert "hub_test__project__read" in listed(
               key!(ctx.staff, ctx.site, "content"),
               "/mcp/content"
             )

      refute "hub_test__project__create" in listed(reader, "/mcp/dev")
      refute "hub_test__project__update" in listed(reader, "/mcp/dev")
      assert "hub_test__project__create" in listed(ctx.key, "/mcp/dev")
    end

    test "the 2026-07-28 answer carries ttlMs, so a client reads the list again", ctx do
      conn =
        "/mcp/dev"
        |> then(&%{build_conn_for_host() | request_path: &1})
        |> with_key(ctx.key)
        |> revision_2026("tools/list", %{})

      assert %{"ttlMs" => ttl, "tools" => tools} =
               conn |> json_response(200) |> Map.fetch!("result")

      assert is_integer(ttl) and ttl > 0
      assert "hub_test__project__create" in Enum.map(tools, & &1["name"])
    end

    test "a tool set to Never is gone from the very next tools/list", ctx do
      assert "hub_test__project__update" in listed(ctx.key, "/mcp/dev")

      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      {:ok, _} =
        StandIns.set_tool_policy(admin, ctx.site.id, Tools.of("hub_test:project:update"), :never)

      refute "hub_test__project__update" in listed(ctx.key, "/mcp/dev")
    end

    test "tools/call by its wire name runs through the door, logged under the real name", ctx do
      assert %{"status" => "ok", "result" => %{"name" => "By name"}} =
               ctx.key
               |> mcp("/mcp/dev", tool("hub_test__project__create", %{"name" => "By name"}))
               |> answer()

      assert %{"errors" => [%{"code" => "not_found"}]} =
               ctx.key
               |> mcp("/mcp/dev", tool("hub_test__project__forged", %{"name" => "No"}))
               |> answer()

      assert [%{name: "By name"}] = Ash.read!(Project, authorize?: false, tenant: ctx.site.id)

      assert HubCall
             |> Ash.read!(authorize?: false, tenant: ctx.site.id)
             |> Enum.map(&{&1.tool, &1.outcome})
             |> Enum.sort() ==
               [{"hub_test:project:create", :ok}, {"hub_test__project__forged", :refused}]
    end

    test "on the 2026-07-28 revision a call by wire name keeps its Mcp-Name header true", ctx do
      conn =
        %{build_conn_for_host() | request_path: "/mcp/dev"}
        |> with_key(ctx.key)
        |> revision_2026(
          "tools/call",
          %{
            "name" => "hub_test__project__create",
            "arguments" => %{"input" => %{"name" => "New"}}
          },
          "hub_test__project__create"
        )

      assert %{"content" => [%{"text" => text} | _rest]} =
               conn |> json_response(200) |> Map.fetch!("result")

      assert %{"status" => "ok"} = Jason.decode!(text)
    end

    test "a tool on Ask first answers asked, and decision_status finishes it", ctx do
      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      {:ok, _} =
        StandIns.set_tool_policy(admin, ctx.site.id, Tools.of("hub_test:project:create"), :ask)

      assert %{"status" => "asked", "call" => call, "card" => card_id} =
               ctx.key
               |> mcp("/mcp/dev", tool("hub_test__project__create", %{"name" => "Asked"}))
               |> answer()

      card = Ash.get!(MishkaAutomation.Wait, card_id, authorize?: false, tenant: ctx.site.id)

      {:ok, _answered} =
        Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.staff)

      assert %{"status" => "ok", "result" => %{"name" => "Asked"}} =
               ctx.key |> mcp("/mcp/dev", tool("decision_status", %{"call" => call})) |> answer()
    end

    test "a full tools/list reads no more than a find_tools does", ctx do
      ctx.key |> mcp("/mcp/dev", rpc("tools/list")) |> result()

      {_list, listing} =
        MishkaAutomation.Test.Case.queries(fn ->
          ctx.key |> mcp("/mcp/dev", rpc("tools/list")) |> result()
        end)

      {_found, finding} =
        MishkaAutomation.Test.Case.queries(fn ->
          ctx.key |> mcp("/mcp/dev", tool("find_tools", %{"text" => "project"})) |> answer()
        end)

      assert length(listing) <= length(finding), "#{inspect(listing)} vs #{inspect(finding)}"
    end
  end

  test "an Origin that is not the site's own is 403", ctx do
    foreign = put_req_header(build_conn_for_host(), "origin", "https://evil.example")
    assert mcp(ctx.key, "/mcp/dev", rpc("tools/list"), foreign).status == 403

    own = put_req_header(build_conn_for_host(), "origin", "http://localhost:4030")
    assert mcp(ctx.key, "/mcp/dev", rpc("tools/list"), own).status == 200
  end

  describe "the Origin check reads the site's addresses as the core does" do
    setup ctx do
      site = ctx.site

      SiteState.save(%{
        id: site.id,
        name: site.name,
        host: site.host,
        priority: site.priority,
        active: site.active,
        master: site.master,
        frontend_domain: "app.example.com:3000",
        allowed_origins: ["https://xn--bcher-kva.example/"]
      })

      :ok
    end

    defp status(ctx, origin) do
      conn = put_req_header(build_conn_for_host(), "origin", origin)
      mcp(ctx.key, "/mcp/dev", rpc("tools/list"), conn).status
    end

    test "a frontend domain written with no scheme allows its origin", ctx do
      assert status(ctx, "https://app.example.com:3000") == 200
      assert status(ctx, "https://other.example.com:3000") == 403
    end

    test "an international allowed origin is the ACE origin a browser sends, in any case", ctx do
      assert status(ctx, "https://xn--bcher-kva.example") == 200
      assert status(ctx, "https://XN--BCHER-KVA.EXAMPLE") == 200
      assert status(ctx, "https://bücher.example") == 403
    end

    test "an origin that is more than a scheme, a host and a port is refused", ctx do
      assert status(ctx, "https://app.example.com:3000") == 200

      for origin <- [
            "https://app.example.com:3000/path",
            "https://user@app.example.com:3000",
            "null"
          ],
          do: assert(status(ctx, origin) == 403, origin)
    end
  end

  test "GET is 405, and the resource's metadata names the hub and the site as its server", ctx do
    assert build_conn_for_host() |> get("/mcp/dev") |> response(405)
    resource = MishkaAutomation.Hub.OAuth.resource_url(%{tenant: ctx.site.id})
    issuer = MishkaAutomation.Hub.OAuth.issuer_url(%{tenant: ctx.site.id})

    for path <- ["/mcp", "/mcp/dev"] do
      assert %{
               "resource" => ^resource,
               "authorization_servers" => [^issuer],
               "bearer_methods_supported" => ["header"],
               "scopes_supported" => scopes
             } =
               build_conn_for_host()
               |> get("/.well-known/oauth-protected-resource" <> path)
               |> json_response(200)

      assert "mcp:dev" in scopes
    end
  end
end
