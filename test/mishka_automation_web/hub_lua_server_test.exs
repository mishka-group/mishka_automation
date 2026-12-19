# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubLuaServerTest do
  @moduledoc """
  Code mode on the hub's address (#184): an agent with a key lists `lua_docs` and `lua_eval`,
  runs one script that calls two tools as the key's person, the initialize answer names the site
  and its address and points to code mode, and a site that turned Lua off lists neither tool nor
  names it.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{HubCall, HubClient, Script}
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Settings

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    staff =
      create_user_with_permissions!(
        ["admin:dashboard:automation:project", "admin:dashboard:automation:hub:keys"],
        site_id: site.id
      )

    key =
      HubClient
      |> Ash.Changeset.for_create(:issue, %{name: "claude", group: "all"},
        actor: staff,
        tenant: site.id
      )
      |> Ash.create!()

    %{key: key}
  end

  defp mcp(%{__metadata__: %{token: token}}, body) do
    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("accept", "application/json, text/event-stream")
    |> put_req_header("mcp-protocol-version", "2025-06-18")
    |> put_req_header("authorization", "Bearer " <> token)
    |> post("/mcp/all", Jason.encode!(body))
  end

  @hello %{
    "protocolVersion" => "2025-06-18",
    "capabilities" => %{},
    "clientInfo" => %{"name" => "test", "version" => "1"}
  }

  defp rpc(method, params \\ %{}),
    do: %{"jsonrpc" => "2.0", "id" => 1, "method" => method, "params" => params}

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

  defp names(key),
    do: key |> mcp(rpc("tools/list")) |> result() |> Map.fetch!("tools") |> Enum.map(& &1["name"])

  test "one lua_eval call runs a script of two tool calls as the key's person", ctx do
    assert "lua_eval" in names(ctx.key) and "lua_docs" in names(ctx.key)

    script = ~S"""
    local a = hub.call("hub_test:project:read", {})
    local b = hub.call("hub_test.my_projects", {})
    return #a.records + #b.records
    """

    %{"content" => [%{"text" => text} | _rest]} =
      ctx.key
      |> mcp(
        rpc("tools/call", %{
          "name" => "lua_eval",
          "arguments" => %{"input" => %{"script" => script}}
        })
      )
      |> result()

    assert %{"status" => "ok", "result" => 0, "calls" => [_a, _b]} = Jason.decode!(text)

    assert ctx.site.id
           |> then(&Ash.read!(HubCall, authorize?: false, tenant: &1))
           |> Enum.map(& &1.tool)
           |> Enum.sort() == ["hub_test.my_projects", "hub_test:project:read", "lua_eval"]
  end

  defp tool_call(key, name, input),
    do:
      key
      |> mcp(rpc("tools/call", %{"name" => name, "arguments" => %{"input" => input}}))

  defp answered(conn) do
    %{"content" => [%{"text" => text} | _rest]} = result(conn)
    Jason.decode!(text)
  end

  test "lua_docs searches the key's tools, a namespace calls one, and a revoked key runs nothing",
       ctx do
    assert %{"tools" => [_first | _rest] = found} =
             ctx.key |> tool_call("lua_docs", %{"search" => "project"}) |> answered()

    assert "cms.hub_test.project.read" in Enum.map(found, & &1["lua"])

    script = "return #cms.hub_test.project.read{ fields = { \"name\" } }.records"

    assert %{"status" => "ok", "result" => 0} =
             ctx.key |> tool_call("lua_eval", %{"script" => script}) |> answered()

    revoked =
      ctx.key
      |> Ash.Changeset.for_update(:revoke, %{why: "gone"}, authorize?: false, tenant: ctx.site.id)
      |> Ash.update!()
      |> Map.put(:__metadata__, ctx.key.__metadata__)

    before = Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id) |> Enum.map(& &1.id)

    for {name, input} <- [{"lua_eval", %{"script" => script}}, {"lua_docs", %{}}],
        do: assert(tool_call(revoked, name, input).status == 401)

    # A refused sign-in leaves its one refused row; nothing ran, so no tool's row.
    assert HubCall
           |> Ash.read!(authorize?: false, tenant: ctx.site.id)
           |> Enum.reject(&(&1.id in before))
           |> Enum.all?(&(&1.outcome == :refused and &1.tool != "hub_test:project:read"))
  end

  defp instructions(key),
    do: key |> mcp(rpc("initialize", @hello)) |> result() |> Map.fetch!("instructions")

  test "the instructions name the site the address acts on and where its pages are", ctx do
    said = instructions(ctx.key)

    assert said =~ ctx.site.name
    assert said =~ MishkaCmsCore.Helpers.site_url(ctx.site.host, "/")
  end

  test "a site with Lua off lists neither code-mode tool, and its instructions name none", ctx do
    assert instructions(ctx.key) =~ "lua_eval"

    {:ok, _} = Settings.put(Script.enabled_key(), false, site_id: ctx.site.id)

    names = names(ctx.key)
    refute "lua_eval" in names or "lua_docs" in names
    assert "call_tool" in names
    refute instructions(ctx.key) =~ "lua"
  end
end
