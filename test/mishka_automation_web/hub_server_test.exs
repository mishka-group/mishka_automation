# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubServerTest do
  @moduledoc """
  The MCP hub's address (#174): with a live key of the site and the group, an agent lists the six
  fixed tools, finds a tool, reads its arguments, calls it as its person and looks at a call that
  asked first; any other key is a 401 that points at the resource's metadata and names the
  group's scope, a site without Automation a 404, and a foreign Origin a 403.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{HubClient, Project}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Settings

  @area "admin:dashboard:automation:project"

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    staff =
      create_user_with_permissions!([@area, "admin:dashboard:automation:hub:keys"],
        site_id: site.id
      )

    master = create_user_with_permissions!(["*"])

    writer =
      HubClient
      |> Ash.Changeset.for_create(
        :master_issue,
        %{site_id: site.id, name: "claude", group: "dev", read_only: false, user_id: staff.id},
        actor: master
      )
      |> Ash.create!()

    %{staff: staff, key: writer}
  end

  defp key!(user, site, group) do
    HubClient
    |> Ash.Changeset.for_create(:issue, %{name: "claude", group: group},
      actor: user,
      tenant: site.id
    )
    |> Ash.create!()
  end

  defp mcp(key, body) when is_map(body), do: mcp(key, "/mcp/dev", body)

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

  test "lists the six fixed tools and no other", ctx do
    names =
      ctx.key
      |> mcp(rpc("tools/list"))
      |> result()
      |> Map.fetch!("tools")
      |> Enum.map(& &1["name"])

    assert Enum.sort(names) ==
             ~w(call_tool decision_status describe_tool find_tools lua_docs lua_eval)
  end

  test "finds a tool, reads its arguments and calls it as the key's person", ctx do
    assert %{"status" => "ok", "tools" => tools} =
             ctx.key |> mcp(tool("find_tools", %{"text" => "create project"})) |> answer()

    assert "hub_test:project:create" in Enum.map(tools, & &1["name"])

    assert %{"status" => "ok", "arguments" => schema} =
             ctx.key
             |> mcp(tool("describe_tool", %{"name" => "hub_test:project:create"}))
             |> answer()

    assert inspect(schema) =~ "name"

    assert %{"status" => "ok", "result" => %{"name" => "From Claude"}} =
             ctx.key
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
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    {:ok, _} =
      StandIns.set_tool_policy(admin, ctx.site.id, Tools.of("hub_test:project:create"), :ask)

    assert %{"status" => "asked", "call" => call} =
             ctx.key
             |> mcp(
               tool("call_tool", %{
                 "name" => "hub_test:project:create",
                 "arguments" => %{"input" => %{"name" => "Later"}}
               })
             )
             |> answer()

    assert %{"status" => "asked"} =
             ctx.key |> mcp(tool("decision_status", %{"call" => call})) |> answer()

    assert %{"status" => "refused", "reason" => "call_not_found", "message" => message} =
             ctx.key
             |> mcp(tool("decision_status", %{"call" => Ecto.UUID.generate()}))
             |> answer()

    refute message =~ "find_tools"

    assert Ash.read!(Project, authorize?: false, tenant: ctx.site.id) == []
  end

  test "every fixed tool counts against the key's calls a minute: a loop of finds or looks waits too",
       ctx do
    looping =
      HubClient
      |> Ash.Changeset.for_create(:issue, %{name: "loop", group: "dev", calls_a_minute: 3},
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
      assert %{"status" => "refused", "reason" => "slow_down", "wait_ms" => ms} =
               looping |> mcp(request) |> answer()

      assert ms in 1..60_000
    end
  end

  test "no key, a revoked key and a key of another group are 401 with the metadata's address",
       ctx do
    revoked =
      ctx.staff
      |> key!(ctx.site, "dev")
      |> Ash.Changeset.for_update(:revoke, %{why: "gone"}, actor: ctx.staff, tenant: ctx.site.id)
      |> Ash.update!()
      |> Map.put(:__metadata__, %{token: ctx.key.__metadata__.token <> "x"})

    for {key, path} <- [{nil, "/mcp/dev"}, {revoked, "/mcp/dev"}, {ctx.key, "/mcp/read"}] do
      conn = mcp(key, path, rpc("tools/list"))
      assert conn.status == 401

      assert [
               ~s(Bearer resource_metadata="http://localhost/.well-known/oauth-protected-resource/mcp", scope="mcp:) <>
                 _group
             ] =
               get_resp_header(conn, "www-authenticate")
    end
  end

  test "every refused key gets the very same answer, so none tells which keys exist", ctx do
    other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
    cache_site(other)
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

    person =
      create_user_with_permissions!([@area, "admin:dashboard:automation:hub:keys"],
        site_id: other.id
      )

    revoked = key!(ctx.staff, ctx.site, "dev")

    revoked
    |> Ash.Changeset.for_update(:revoke, %{why: "gone"}, actor: ctx.staff, tenant: ctx.site.id)
    |> Ash.update!()

    ended = key!(ctx.staff, ctx.site, "dev")
    Ash.Seed.update!(ended, %{ends_at: DateTime.add(DateTime.utc_now(), -1, :second)})

    tokens = [
      "mhub_" <> String.duplicate("A", 43),
      "mhub_short",
      "not-a-key",
      "a.b.c",
      revoked.__metadata__.token,
      ended.__metadata__.token,
      key!(person, other, "dev").__metadata__.token,
      key!(ctx.staff, ctx.site, "read").__metadata__.token
    ]

    answers =
      for token <- tokens do
        conn =
          mcp(
            nil,
            "/mcp/dev",
            rpc("tools/list"),
            put_req_header(build_conn_for_host(), "authorization", "Bearer " <> token)
          )

        {conn.status, get_resp_header(conn, "www-authenticate"), conn.resp_body}
      end

    assert [{401, [_challenge], _body}] = Enum.uniq(answers)
  end

  test "a key of another site is 401 on this site's address" do
    other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
    cache_site(other)
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

    person =
      create_user_with_permissions!([@area, "admin:dashboard:automation:hub:keys"],
        site_id: other.id
      )

    theirs = key!(person, other, "dev")

    assert mcp(theirs, rpc("tools/list")).status == 401

    assert mcp(theirs, "/mcp/dev", rpc("tools/list"), build_conn_for_host(other.host)).status ==
             200
  end

  test "a group that does not exist is 404", ctx do
    assert mcp(ctx.key, "/mcp/nowhere", rpc("tools/list")).status == 404
  end

  test "a site with Automation switched off answers 404, the core's own for an off extension",
       ctx do
    Settings.put("mishka_automation.active", false, site_id: ctx.site.id)

    assert_error_sent(404, fn -> mcp(ctx.key, rpc("tools/list")) end)
  end

  test "an Origin that is not the site's own is 403", ctx do
    foreign = put_req_header(build_conn_for_host(), "origin", "https://evil.example")
    assert mcp(ctx.key, "/mcp/dev", rpc("tools/list"), foreign).status == 403

    own = put_req_header(build_conn_for_host(), "origin", "http://localhost:4030")
    assert mcp(ctx.key, "/mcp/dev", rpc("tools/list"), own).status == 200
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
