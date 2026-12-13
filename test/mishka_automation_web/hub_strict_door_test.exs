# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubStrictDoorTest do
  @moduledoc """
  The signed-in door takes only what the MCP spec and each tool name (`MishkaAutomation.Hub.Message`,
  `MishkaAutomation.Hub.DoorInput`, `MishkaAutomation.Hub.Tool.arranged/2`): real clients'
  messages pass; a key the spec does not name, a fixed tool's argument beside `input`, a key
  beside a tool's `input` and a body too big are refused with one sentence, logged once, and
  nothing runs; a stranger with no key is still a 401, before the body is read.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{HubCall, HubClient}
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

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

    %{token: key.__metadata__.token}
  end

  defp post_mcp(token, body, version \\ "2025-06-18") do
    conn =
      build_conn_for_host()
      |> put_req_header("content-type", "application/json")
      |> put_req_header("accept", "application/json, text/event-stream")
      |> put_req_header("mcp-protocol-version", version)

    conn = if token, do: put_req_header(conn, "authorization", "Bearer " <> token), else: conn
    post(conn, "/mcp/all", Jason.encode!(body))
  end

  defp rpc(method, params, id \\ 1),
    do: %{"jsonrpc" => "2.0", "id" => id, "method" => method, "params" => params}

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

  defp tool_text(conn) do
    %{"content" => [%{"text" => text} | _rest]} = result(conn)
    text
  end

  defp calls(ctx), do: Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)

  describe "real clients pass" do
    test "the initialize of Claude Code, Cursor, VS Code and OpenCode", ctx do
      for {name, capabilities} <- [
            {"claude-code", %{"roots" => %{}, "elicitation" => %{}}},
            {"cursor-vscode", %{"tools" => true, "roots" => %{"listChanged" => false}}},
            {"Visual Studio Code", %{"roots" => %{"listChanged" => true}, "sampling" => %{}}},
            {"opencode", %{}}
          ] do
        params = %{
          "protocolVersion" => "2025-06-18",
          "capabilities" => capabilities,
          "clientInfo" => %{"name" => name, "version" => "1.0.0"}
        }

        assert %{"serverInfo" => %{"name" => _server}} =
                 ctx.token |> post_mcp(rpc("initialize", params)) |> result()
      end
    end

    test "tools/list and a fixed tool's call with _meta and the input wrapper", ctx do
      meta = %{"progressToken" => "p1"}

      assert %{"tools" => [_ | _]} =
               ctx.token |> post_mcp(rpc("tools/list", %{"_meta" => meta})) |> result()

      text =
        ctx.token
        |> post_mcp(
          rpc("tools/call", %{
            "name" => "find_tools",
            "arguments" => %{"input" => %{"text" => "project"}},
            "_meta" => meta
          })
        )
        |> tool_text()

      assert %{"status" => "ok", "tools" => [_ | _]} = Jason.decode!(text)
    end
  end

  describe "refused, with one sentence, logged once" do
    test "a key the message does not take is a JSON-RPC error naming it, and nothing runs", ctx do
      body = Map.put(rpc("tools/call", %{"name" => "find_tools", "arguments" => %{}}), "x", 1)

      {read, log} =
        with_log(fn ->
          {conn, read} = MishkaAutomation.Test.Case.queries(fn -> post_mcp(ctx.token, body) end)

          assert %{
                   "id" => 1,
                   "error" => %{"code" => -32_600, "message" => "x is not taken here."}
                 } =
                   json_response(conn, 400)

          read
        end)

      assert log |> String.split("MCP message refused: x is not taken here.") |> length() == 2
      refute "mishka_automation_hub_calls" in read
      assert calls(ctx) == []
    end

    test "a params key a method does not take is -32602", ctx do
      conn = post_mcp(ctx.token, rpc("tools/call", %{"name" => "find_tools", "limit" => 5}))

      assert %{"error" => %{"code" => -32_602, "message" => "params.limit is not taken here."}} =
               json_response(conn, 400)
    end

    test "a stranger with no key is 401 before the body is read", _ctx do
      conn = post_mcp(nil, Map.put(rpc("tools/list", %{}), "x", 1))
      assert conn.status == 401
    end

    test "a body over 1024 KiB is 413", ctx do
      big = String.duplicate("a", 1024 * 1024)

      conn =
        post_mcp(ctx.token, rpc("tools/call", %{"name" => "x", "arguments" => %{"b" => big}}))

      assert conn.status == 413
    end

    @tag :capture_log
    test "a fixed tool's argument beside input, an unknown one, a long text or a bad call id",
         ctx do
      for {name, arguments, said} <- [
            {"find_tools", %{"text" => "project"},
             "text was sent beside input. Put every argument inside input."},
            {"find_tools", %{"input" => %{"words" => "project"}},
             "input.words is not taken here."},
            {"describe_tool", %{"input" => %{"name" => String.duplicate("n", 201)}},
             "input.name is too long or too large."},
            {"decision_status", %{"input" => %{"call" => "not-an-id"}},
             "input.call is an id the hub gave (a UUID)."},
            {"call_tool", %{"input" => %{"arguments" => %{}}}, "input.name is missing."}
          ] do
        conn = post_mcp(ctx.token, rpc("tools/call", %{"name" => name, "arguments" => arguments}))
        assert %{"isError" => true, "content" => [%{"text" => ^said}]} = result(conn)
      end

      assert calls(ctx) == []
    end

    @tag :capture_log
    test "a key beside a tool's proper input is named, and the tool does not run", ctx do
      text =
        ctx.token
        |> post_mcp(
          rpc("tools/call", %{
            "name" => "call_tool",
            "arguments" => %{
              "input" => %{
                "name" => "hub_test:project:read",
                "arguments" => %{"input" => %{}, "limit" => 5, "status" => "draft"}
              }
            }
          })
        )
        |> tool_text()

      assert %{"status" => "failed", "message" => message} = Jason.decode!(text)
      assert message == "status was sent beside input. Put every argument inside input."
      assert [%HubCall{outcome: :failed, tool: "hub_test:project:read"}] = calls(ctx)
    end
  end
end
