# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubStrictDoorTest do
  @moduledoc """
  The signed-in door takes only what the MCP spec and each tool name (`MishkaAutomation.Hub.Message`,
  `MishkaAutomation.Hub.DoorInput`, `MishkaAutomation.Hub.Tool.arranged/2`): real clients'
  messages pass; a key the spec does not name, a batch on a protocol that has none, a fixed
  tool's argument beside `input`, a key beside a tool's `input` and a body too big are refused
  with one sentence, logged once, and nothing runs; a stranger with no key is still a 401, before
  the body is read. Every refusal of a tool's input is a tool error (`isError: true`, its text
  and its `structuredContent` the error table of `MishkaAutomation.Hub.Error`, class `invalid`,
  one sentence an error) and
  one `refused` row that keeps the sentence, counted against the
  key's calls a minute; a refusal of the message itself (`400`, `413`) leaves no row (ADR 0025).
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Hub.{Catalog, Numbers, Tool}
  alias MishkaAutomation.{HubCall, HubClient, Tools, Wait}
  alias MishkaAutomation.Settings.{SiteLimits, StandIns}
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

    %{token: key.__metadata__.token, staff: staff}
  end

  defp post_mcp(token, body, version \\ "2025-06-18", session \\ nil) do
    conn =
      build_conn_for_host()
      |> put_req_header("content-type", "application/json")
      |> put_req_header("accept", "application/json, text/event-stream")
      |> put_req_header("mcp-protocol-version", version)

    conn = if session, do: put_req_header(conn, "mcp-session-id", session), else: conn

    conn = if token, do: put_req_header(conn, "authorization", "Bearer " <> token), else: conn
    post(conn, "/mcp/all", JSON.encode!(body))
  end

  defp post_raw(token, body) do
    conn =
      build_conn_for_host()
      |> put_req_header("content-type", "application/json")
      |> put_req_header("accept", "application/json, text/event-stream")
      |> put_req_header("mcp-protocol-version", "2025-06-18")

    conn = if token, do: put_req_header(conn, "authorization", "Bearer " <> token), else: conn
    post(conn, "/mcp/all", body)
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
    |> JSON.decode!()
    |> Map.fetch!("result")
  end

  defp tool_text(conn) do
    %{"content" => [%{"text" => text} | _rest]} = result(conn)
    text
  end

  defp calls(ctx), do: Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)

  # A refusal is a tool error whose text is the error table, the same table as its structured
  # content (ADR 0030 point 6): class invalid, one sentence each.
  defp refused_table(conn) do
    assert %{"isError" => true, "content" => [%{"type" => "text", "text" => text}]} =
             result = result(conn)

    assert %{"class" => "invalid", "errors" => [_ | _]} = table = JSON.decode!(text)
    assert result["structuredContent"] == table
    table
  end

  defp refused_text(conn),
    do: conn |> refused_table() |> Map.fetch!("errors") |> Enum.map_join(" ", & &1["message"])

  defp key!(ctx, attrs) do
    staff =
      create_user_with_permissions!(
        ["admin:dashboard:automation:project", "admin:dashboard:automation:hub:keys"],
        site_id: ctx.site.id
      )

    key =
      HubClient
      |> Ash.Changeset.for_create(:issue, Map.merge(%{name: "tight", group: "all"}, attrs),
        actor: staff,
        tenant: ctx.site.id
      )
      |> Ash.create!()

    key.__metadata__.token
  end

  test "each message of a key counts, lists too, and over the site's most it waits; another key goes on",
       ctx do
    for {key, most} <- [{"messages", 4}, {"calls", 1}] do
      {:ok, _set} = Settings.put("automation.hub.#{key}_per_minute", most, site_id: ctx.site.id)
    end

    list = rpc("tools/list", %{})
    assert %{"tools" => _tools} = ctx.token |> post_mcp(list) |> result()

    # A batch counts each of its messages.
    assert response(post_mcp(ctx.token, [list, list, list], "2025-03-26"), 200)

    waits = post_mcp(ctx.token, list)
    assert json_response(waits, 429)["error"] =~ "Too many messages this minute."
    assert [seconds] = get_resp_header(waits, "retry-after")
    assert String.to_integer(seconds) in 1..60

    assert response(post_mcp(ctx.token, list), 429)
    assert [%{tool: "tools/list", outcome: :refused, reason: "slow_down"}] = calls(ctx)

    assert %{"tools" => _tools} = ctx |> key!(%{}) |> post_mcp(list) |> result()
  end

  test "a site that lets a caller call more takes at least twice as many messages", ctx do
    {:ok, _set} =
      Settings.put("automation.hub.calls_per_minute", 6000, site_id: ctx.site.id)

    assert SiteLimits.hub_messages(ctx.site.id) == 12_000
    assert SiteLimits.hub_messages(nil) == 1200
  end

  describe "the app a card names" do
    setup ctx do
      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      tool = Tools.of("hub_test:project:create")
      {:ok, _asks} = StandIns.set_tool_policy(admin, ctx.site.id, tool, :ask)
      %{token: writer!(ctx, "claude-writes")}
    end

    defp writer!(ctx, name) do
      HubClient
      |> Ash.Changeset.for_create(:issue, %{name: name, group: "all", read_only: false},
        actor: ctx.staff,
        tenant: ctx.site.id
      )
      |> Ash.create!()
      |> then(& &1.__metadata__.token)
    end

    # The id of the session an agent called `name` begins, as its client sends it back.
    defp begun(token, name) do
      conn =
        post_mcp(
          token,
          rpc("initialize", %{
            "protocolVersion" => "2025-06-18",
            "capabilities" => %{},
            "clientInfo" => %{"name" => name, "version" => "1.0.0"}
          })
        )

      {conn.status, conn |> get_resp_header("mcp-session-id") |> List.first()}
    end

    # The app and the title of the card a call of that session raises.
    defp asked_by(ctx, token, session, extra \\ %{}) do
      said = "Project #{System.unique_integer([:positive])}"

      input = %{
        "name" => "hub_test:project:create",
        "arguments" => %{"input" => %{"name" => said}}
      }

      call = Map.merge(%{"name" => "call_tool", "arguments" => %{"input" => input}}, extra)
      conn = post_mcp(token, rpc("tools/call", call), "2025-06-18", session)
      assert %{"status" => "asked"} = conn |> tool_text() |> JSON.decode!()

      Wait
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)
      |> Enum.find_value(
        &(&1.decision["what"] == said && {&1.decision["app"], unmarked(&1.title)})
      )
    end

    test "is that of the call's own session, never of another one of the same key", ctx do
      assert {200, cursor} = begun(ctx.token, "Cursor")
      assert cursor =~ ~r/^[\x21-\x7E]+$/
      assert {200, codex} = begun(ctx.token, "codex")

      assert {"Codex", _title} = asked_by(ctx, ctx.token, codex)
      assert {"Cursor", "“Cursor” wants to" <> _use} = asked_by(ctx, ctx.token, cursor)

      # The name is that of its own key: another key's session names nobody.
      other = writer!(ctx, "other")
      assert {nil, _title} = asked_by(ctx, other, cursor)
    end

    test "is none for a session that named none, was refused, or never began", ctx do
      assert {200, _cursor} = begun(ctx.token, "Cursor")
      assert {200, unnamed} = begun(ctx.token, "")
      assert {:ok, _id} = Ecto.UUID.cast(unnamed)
      assert {400, nil} = begun(ctx.token, String.duplicate("x", 257))

      # A call needs no session, so it passes, without a name.
      for session <- [unnamed, nil, "not one of ours"] do
        assert {nil, "An agent wants to" <> _use} = asked_by(ctx, ctx.token, session)
      end
    end

    test "is the one the message itself names, where a client names itself in each", ctx do
      assert {200, cursor} = begun(ctx.token, "Cursor")

      meta = %{
        "_meta" => %{
          "io.modelcontextprotocol/clientInfo" => %{"name" => "my-agent", "version" => "1"}
        }
      }

      assert {"my-agent", _title} = asked_by(ctx, ctx.token, cursor, meta)
    end
  end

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

      assert %{"status" => "ok", "tools" => [_ | _]} = JSON.decode!(text)
    end
  end

  describe "what leaves a row" do
    test "find_tools and describe_tool read the catalogue and write no row", ctx do
      find = %{"name" => "find_tools", "arguments" => %{"input" => %{"text" => "project"}}}

      describe = %{
        "name" => "describe_tool",
        "arguments" => %{"input" => %{"name" => "hub_test:project:read"}}
      }

      {_conns, read} =
        MishkaAutomation.Test.Case.queries(fn ->
          for {params, id} <- [{find, 1}, {describe, 2}] do
            assert %{"status" => "ok"} =
                     ctx.token
                     |> post_mcp(rpc("tools/call", params, id))
                     |> tool_text()
                     |> JSON.decode!()
          end
        end)

      refute "mishka_automation_hub_calls" in read
      assert calls(ctx) == []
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

    test "a message with no method is 400 with id null, one warning and no row", ctx do
      {conn, log} =
        with_log(fn -> post_mcp(ctx.token, %{"jsonrpc" => "2.0", "params" => %{}}) end)

      assert %{"id" => nil, "error" => %{"code" => -32_600, "message" => "method is missing."}} =
               json_response(conn, 400)

      assert log |> String.split("MCP message refused: method is missing.") |> length() == 2
      assert calls(ctx) == []
    end

    test "a request whose id is null is 400 with -32600, as any other id it may not have", ctx do
      for id <- [nil, %{"x" => 1}, String.duplicate("i", 257)] do
        conn = post_mcp(ctx.token, rpc("tools/list", %{}, id))

        assert %{"id" => nil, "error" => %{"code" => -32_600, "message" => said}} =
                 json_response(conn, 400)

        assert said =~ "id"
      end

      assert calls(ctx) == []
    end

    test "a params key a method does not take is -32602", ctx do
      conn = post_mcp(ctx.token, rpc("tools/call", %{"name" => "find_tools", "limit" => 5}))

      assert %{"error" => %{"code" => -32_602, "message" => "params.limit is not taken here."}} =
               json_response(conn, 400)
    end

    test "a body that is not JSON is the Parse error -32700 with id null, once, and no row",
         ctx do
      for body <- [~s({"jsonrpc": "2.0", "id": 1, "method": ), "", "nope"] do
        {conn, log} = with_log(fn -> post_raw(ctx.token, body) end)

        assert %{
                 "jsonrpc" => "2.0",
                 "id" => nil,
                 "error" => %{"code" => -32_700, "message" => message}
               } = json_response(conn, 400)

        assert message == "The body is not JSON. Send one JSON-RPC message."
        assert log |> String.split("MCP message refused: The body is not JSON.") |> length() == 2
      end

      assert calls(ctx) == []
    end

    test "a stranger's body that is not JSON is 401, never the parse error", _ctx do
      assert post_raw(nil, "nope").status == 401
    end

    test "a stranger with no key is 401 before the body is read", _ctx do
      conn = post_mcp(nil, Map.put(rpc("tools/list", %{}), "x", 1))
      assert conn.status == 401
    end

    test "a body over 1024 KiB is 413, and leaves no row", ctx do
      big = String.duplicate("a", 1024 * 1024)

      {conn, log} =
        with_log(fn ->
          post_mcp(ctx.token, rpc("tools/call", %{"name" => "x", "arguments" => %{"b" => big}}))
        end)

      assert conn.status == 413
      assert log |> String.split("MCP message refused: too big") |> length() == 2
      assert calls(ctx) == []
    end

    test "a batch on a protocol from 2025-06-18 is refused with one warning, and no row", ctx do
      batch = %{"_json" => [rpc("ping", nil), rpc("tools/list", %{}, 2)]}

      for version <- ~w(2025-06-18 2025-11-25) do
        {conn, log} = with_log(fn -> post_mcp(ctx.token, batch["_json"], version) end)

        assert %{
                 "jsonrpc" => "2.0",
                 "id" => nil,
                 "error" => %{"code" => -32_600, "message" => message}
               } = json_response(conn, 400)

        assert message ==
                 "A batch is not taken on protocol #{version}. Send one message a request."

        assert log |> String.split("MCP message refused: #{message}") |> length() == 2
      end

      assert calls(ctx) == []
    end

    test "a batch on 2025-03-26 is still answered", ctx do
      conn = post_mcp(ctx.token, [rpc("ping", nil), rpc("tools/list", %{}, 2)], "2025-03-26")
      assert [%{"id" => 1}, %{"id" => 2}] = conn |> response(200) |> JSON.decode!()
    end

    @tag :capture_log
    test "a fixed tool's argument beside input, an unknown one, a long text or a bad call id",
         ctx do
      refusals = [
        {"find_tools", %{"text" => "project"},
         "text was sent beside input. Put every argument inside input.", "unknown"},
        {"find_tools", %{"input" => %{"words" => "project"}}, "input.words is not taken here.",
         "unknown"},
        {"describe_tool", %{"input" => %{"name" => String.duplicate("n", 201)}},
         "input.name is at most 200 letters.", "long"},
        {"describe_tool", %{"input" => %{}}, "input.name is missing.", "value"},
        {"decision_status", %{"input" => %{"call" => "not-an-id"}},
         "input.call is an id the hub gave (a UUID).", "value"},
        {"call_tool", %{"input" => %{"arguments" => %{}}}, "input.name is missing.", "value"},
        {"lua_eval", %{"input" => %{"script" => String.duplicate("x", 20_001)}},
         "input.script is at most 20000 letters.", "long"},
        {"lua_docs", %{"input" => %{"name" => 5}}, "input.name is text.", "value"},
        {"lua_docs", %{"input" => %{"name" => "errors", "search" => "entry"}},
         "Send name or search, not both: search finds names, name reads one.", "value"}
      ]

      for {name, arguments, said, _kind} <- refusals do
        conn = post_mcp(ctx.token, rpc("tools/call", %{"name" => name, "arguments" => arguments}))
        assert refused_text(conn) == said
      end

      rows = ctx |> calls() |> Enum.sort_by(& &1.inserted_at, DateTime)

      assert Enum.map(
               rows,
               &{&1.tool, &1.outcome, &1.reason, HubCall.refusal(&1), HubCall.refusal_kind(&1)}
             ) ==
               Enum.map(refusals, fn {name, _arguments, said, kind} ->
                 {name, :refused, "invalid", said, kind}
               end)

      assert {:ok, %{calls: 9, refused: 9}} = Numbers.of(ctx.site.id)
    end

    @tag :capture_log
    test "a fixed tool's refused input counts against the key's calls a minute", ctx do
      token = key!(ctx, %{calls_a_minute: 1})

      bad = rpc("tools/call", %{"name" => "describe_tool", "arguments" => %{"input" => %{}}})
      assert token |> post_mcp(bad) |> refused_text() == "input.name is missing."

      good =
        rpc("tools/call", %{
          "name" => "find_tools",
          "arguments" => %{"input" => %{"text" => "project"}}
        })

      assert %{"errors" => [%{"code" => "slow_down"}]} =
               token |> post_mcp(good) |> tool_text() |> JSON.decode!()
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
        |> refused_table()

      said = "status was sent beside input. Put every argument inside input."

      assert %{
               "errors" => [
                 %{"code" => "unknown_key", "fields" => ["status"], "message" => ^said}
               ]
             } =
               text

      assert [%HubCall{outcome: :refused, reason: "invalid", tool: "hub_test:project:read"} = row] =
               calls(ctx)

      assert HubCall.refusal(row) == said
      assert HubCall.refusal_kind(row) == "unknown"
    end

    @tag :capture_log
    test "a record that is not there is said as a record, not a tool, and a malformed id is invalid input naming it",
         ctx do
      token = key!(ctx, %{read_only: false})

      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      name = "automation:project:update"

      {:ok, _alone} =
        MishkaAutomation.Settings.StandIns.set_tool_policy(
          admin,
          ctx.site.id,
          MishkaAutomation.Tools.of(name),
          :alone
        )

      called = fn id ->
        token
        |> post_mcp(
          rpc("tools/call", %{
            "name" => "call_tool",
            "arguments" => %{
              "input" => %{
                "name" => name,
                "arguments" => %{"id" => id, "input" => %{"name" => "Renamed"}}
              }
            }
          })
        )
        |> result()
      end

      assert %{"isError" => true, "structuredContent" => missing} = called.(Ecto.UUID.generate())
      assert %{"class" => "not_found", "errors" => [%{"code" => "not_found"} = error]} = missing
      refute error["message"] =~ "tool"
      assert error["message"] =~ "No record"

      assert %{"isError" => true, "structuredContent" => malformed} = called.("not-a-uuid")

      assert %{
               "class" => "invalid",
               "errors" => [%{"code" => "invalid_input", "fields" => ["id"], "message" => said}]
             } = malformed

      assert said =~ "id"
    end

    test "a tool's limit, offset or unknown key is a tool error, and its row is refused", ctx do
      [read] = for %{name: "hub_test:project:read"} = tool <- Catalog.tools(), do: tool
      most = Tool.page_size(read)

      refusals = [
        {%{"limit" => most + 1}, "limit must be a whole number from 1 to #{most}.", "value"},
        {%{"offset" => "x"}, "offset must be a whole number from 0 to 10000.", "value"},
        {%{"sort" => Enum.map(1..21, &"f#{&1}")}, "sort holds at most 20 items.", "long"},
        {%{"zz" => 1}, "hub_test:project:read does not take zz", "unknown"}
      ]

      for {arguments, said, _kind} <- refusals do
        text =
          ctx.token
          |> post_mcp(
            rpc("tools/call", %{
              "name" => "call_tool",
              "arguments" => %{
                "input" => %{"name" => "hub_test:project:read", "arguments" => arguments}
              }
            })
          )
          |> refused_text()

        assert text =~ said
      end

      rows = ctx |> calls() |> Enum.sort_by(& &1.inserted_at, DateTime)
      assert Enum.all?(rows, &(&1.outcome == :refused and &1.reason == "invalid"))

      assert Enum.map(rows, &HubCall.refusal_kind/1) ==
               Enum.map(refusals, fn {_arguments, _said, kind} -> kind end)

      assert Enum.all?(rows, &(HubCall.refusal(&1) =~ ~r/limit|offset|sort|zz/))
    end
  end
end
