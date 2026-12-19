# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubOpenDoorTest do
  @moduledoc """
  The HTTP door of an MCP open to anyone (#188 stage 7, ADR 0024): a stranger with no key lists
  and calls its open tools, and every way past it is refused: a tool it did not open, a change, a
  staff tool, another site's data, a closed site, a paused MCP, too many calls, a body too big or
  not JSON or a batch, a foreign `Origin`, and a key or token, which is never read there.
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  @moduletag :capture_log

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub
  import MishkaAutomation.Test.HubOpenCase, only: [close_site!: 2]

  alias MishkaAutomation.Hub.{Call, OpenLimits, OpenLog}
  alias MishkaAutomation.HubCall
  alias MishkaAutomation.Test.Hooks.HubBoardTools
  alias MishkaAutomation.Test.HubBoard.Notice
  alias MishkaAutomationWeb.Hub.HubController
  alias MishkaCmsCore.Install.Extensions

  @manage "admin:dashboard:automation:hub:manage"
  @keys "admin:dashboard:automation:hub:keys"
  @open ["board.notices", "board.notice"]

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in("hub:tools", HubBoardTools)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    master = create_user_with_permissions!(["*"], [])
    admin = create_user_with_permissions!([@manage, @keys], site_id: site.id)

    mcp =
      hub_mcp!(
        key: "board",
        access: :open,
        tools: @open,
        why: "The board is public",
        actor: admin,
        tenant: site.id
      )

    %{admin: admin, master: master, mcp: mcp, ip: address()}
  end

  # Each test calls from its own address, so the node's counter of one address is its own.
  defp address,
    do:
      {203, 0, rem(System.unique_integer([:positive]), 250),
       rem(System.unique_integer([:positive]), 250)}

  defp conn(ctx, host \\ "localhost"), do: %{build_conn_for_host(host) | remote_ip: ctx.ip}

  defp open_post(ctx, method, params \\ %{}, opts \\ []) do
    ctx
    |> conn(Keyword.get(opts, :host, "localhost"))
    |> call_hub(opts[:token], Keyword.get(opts, :path, "board"), method, params)
  end

  defp raw(ctx, body, headers) do
    conn =
      Enum.reduce(headers, conn(ctx), fn {key, value}, conn ->
        put_req_header(conn, key, value)
      end)

    Phoenix.ConnTest.dispatch(
      conn,
      Application.fetch_env!(:mishka_cms_core, :endpoint),
      :post,
      "/mcp/board",
      body
    )
  end

  defp notice!(site_id, attrs \\ %{}) do
    n = System.unique_integer([:positive])

    Notice
    |> Ash.Changeset.for_create(
      :seed,
      Map.merge(
        %{site_id: site_id, title: "Notice #{n}", slug: "n-#{n}", body: "Read", secret: "s#{n}"},
        attrs
      ),
      tenant: site_id
    )
    |> Ash.create!(authorize?: false)
  end

  defp call_text(conn) do
    {200, %{"content" => [%{"text" => text}]}} = hub_answer(conn)
    JSON.decode!(text)
  end

  # A refusal of input is a tool error whose text and structured content are the error table:
  # class invalid, one sentence each.
  defp refused_text(conn) do
    assert {200,
            %{
              "isError" => true,
              "content" => [%{"type" => "text", "text" => text}],
              "structuredContent" => table
            }} = hub_answer(conn)

    assert %{"class" => "invalid", "errors" => [_ | _] = errors} = JSON.decode!(text)
    assert JSON.decode!(text) == table
    Enum.map_join(errors, " ", & &1["message"])
  end

  describe "a stranger with no key" do
    test "lists the three fixed tools and the open ones, with no CORS or sign-in header", ctx do
      conn = open_post(ctx, "tools/list")

      assert {200, %{"tools" => tools}} = hub_answer(conn)

      assert tools |> Enum.map(& &1["name"]) |> Enum.sort() ==
               ~w(board-notice board-notices call_tool describe_tool find_tools)

      assert Plug.Conn.get_resp_header(conn, "access-control-allow-origin") == []
      assert Plug.Conn.get_resp_header(conn, "www-authenticate") == []
      assert Plug.Conn.get_resp_header(conn, "mcp-session-id") == []
    end

    test "initialize answers with no session, a notification is 202", ctx do
      assert {200, %{"capabilities" => %{"tools" => _tools}}} =
               ctx
               |> open_post("initialize", %{
                 "protocolVersion" => "2025-06-18",
                 "capabilities" => %{"roots" => %{}},
                 "clientInfo" => %{"name" => "claude-code", "version" => "2.1.0"}
               })
               |> hub_answer()

      conn =
        raw(ctx, ~s({"jsonrpc":"2.0","method":"notifications/initialized"}), [
          {"content-type", "application/json"}
        ])

      assert conn.status == 202
    end

    test "reads the published notices, only their open fields, in one call", ctx do
      shown = notice!(ctx.site.id)
      hidden = notice!(ctx.site.id, %{published: false})

      answer =
        ctx
        |> open_post("tools/call", %{"name" => "board-notices", "arguments" => %{}})
        |> call_text()

      ids = Enum.map(answer["result"]["records"], & &1["id"])
      assert shown.id in ids
      refute hidden.id in ids
      refute Enum.any?(answer["result"]["records"], &Map.has_key?(&1, "secret"))
    end

    test "the tools' schemas name only what a stranger may send", ctx do
      {200, %{"tools" => tools}} = ctx |> open_post("tools/list") |> hub_answer()
      list = Enum.find(tools, &(&1["name"] == "board-notices"))["inputSchema"]
      one = Enum.find(tools, &(&1["name"] == "board-notice"))["inputSchema"]

      assert list["properties"] |> Map.keys() |> Enum.sort() == ~w(input limit offset)
      assert list["properties"]["limit"]["maximum"] == 20
      assert Map.keys(one["properties"]) == ["input"]

      described =
        ctx
        |> open_post("tools/call", %{
          "name" => "describe_tool",
          "arguments" => %{"name" => "board.notices"}
        })
        |> call_text()

      assert described["arguments"] == list
      refute JSON.encode!(tools) =~ ~r/"filter"|"sort"|"result_type"|secret/
    end

    test "call_tool and describe_tool take a tool's name on the wire too", ctx do
      shown = notice!(ctx.site.id)

      answer =
        ctx
        |> open_post("tools/call", %{
          "name" => "call_tool",
          "arguments" => %{"name" => "board-notices", "arguments" => %{}}
        })
        |> call_text()

      assert answer["status"] == "ok"
      assert shown.id in Enum.map(answer["result"]["records"], & &1["id"])

      described =
        ctx
        |> open_post("tools/call", %{
          "name" => "describe_tool",
          "arguments" => %{"name" => "board-notices"}
        })
        |> call_text()

      assert described["name"] == "board.notices"
    end

    test "a draft never leaks, whichever way a stranger asks", ctx do
      shown = notice!(ctx.site.id)
      draft = notice!(ctx.site.id, %{published: false})

      listed =
        ctx
        |> open_post("tools/call", %{"name" => "board-notices", "arguments" => %{"limit" => 20}})
        |> call_text()

      ids = Enum.map(listed["result"]["records"], & &1["id"])
      assert shown.id in ids
      refute draft.id in ids

      one =
        ctx
        |> open_post("tools/call", %{
          "name" => "board-notice",
          "arguments" => %{"input" => %{"slug" => draft.slug}}
        })
        |> call_text()

      assert %{"errors" => [%{"message" => "Nothing public was found by these words."}]} = one

      filtered =
        ctx
        |> open_post("tools/call", %{
          "name" => "board-notices",
          "arguments" => %{"filter" => %{"published" => false}}
        })
        |> refused_text()

      assert filtered =~ "does not take filter"
      refute filtered =~ draft.id
    end

    test "a call costs no read of the MCP's row and no write but the counters", ctx do
      notice!(ctx.site.id)

      {conn, read} =
        MishkaAutomation.Test.Case.queries(fn ->
          open_post(ctx, "tools/call", %{"name" => "board-notices", "arguments" => %{}})
        end)

      assert conn.status == 200
      refute "mishka_automation_hub_mcps" in read
      refute "mishka_automation_hub_calls" in read
      refute "mishka_automation_hub_clients" in read
    end

    test "a tool it did not open, a change and a staff tool are not found", ctx do
      for name <- [
            "board.all_notices",
            "board-all_notices",
            "board.hide",
            "decision_status",
            "lua_eval"
          ] do
        answer =
          ctx |> open_post("tools/call", %{"name" => name, "arguments" => %{}}) |> call_text()

        assert answer["class"] == "not_found"
      end

      for name <- ["board.all_notices", "board.hide"] do
        answer =
          ctx
          |> open_post("tools/call", %{"name" => "call_tool", "arguments" => %{"name" => name}})
          |> call_text()

        assert answer["class"] == "not_found"
      end
    end

    test "another site's open MCP of the same key shows only that site's notices", ctx do
      mine = notice!(ctx.site.id)
      other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
      cache_site(other)
      :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

      assert {404, _missing} =
               ctx |> open_post("tools/list", %{}, host: other.host) |> hub_answer()

      other_admin = create_user_with_permissions!([@manage], site_id: other.id)

      hub_mcp!(
        key: "board",
        access: :open,
        tools: @open,
        why: "Public",
        actor: other_admin,
        tenant: other.id
      )

      answer =
        ctx
        |> open_post("tools/call", %{"name" => "board-notices", "arguments" => %{}},
          host: other.host
        )
        |> call_text()

      refute mine.id in Enum.map(answer["result"]["records"], & &1["id"])
    end
  end

  describe "refused" do
    test "a site a master closed is 404, and says so in telemetry", ctx do
      ref = :telemetry_test.attach_event_handlers(self(), [HubController.closed_event()])
      close_site!(ctx.site.id, ctx.master)

      assert {404, _missing} = ctx |> open_post("tools/list") |> hub_answer()
      assert_receive {_event, ^ref, _measurements, %{group: "board"}}
    end

    test "a paused MCP is 404 at once", ctx do
      ctx.mcp
      |> Ash.Changeset.for_update(:pause, %{}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.update!()

      assert {404, _missing} = ctx |> open_post("tools/list") |> hub_answer()
    end

    test "an unknown address is 404, never 401", ctx do
      assert {404, _missing} = ctx |> open_post("tools/list", %{}, path: "nope") |> hub_answer()
    end

    test "the twenty-first call of a minute from one address is 429 with retry-after", ctx do
      ref = :telemetry_test.attach_event_handlers(self(), [OpenLimits.slowed_event()])

      for _n <- 1..20, do: assert(open_post(ctx, "tools/list").status == 200)

      conn = open_post(ctx, "tools/list")
      assert conn.status == 429
      assert [seconds] = Plug.Conn.get_resp_header(conn, "retry-after")
      assert String.to_integer(seconds) in 1..60
      assert_receive {_event, ^ref, _measurements, %{counter: :address, address_hash: hash}}
      refute hash =~ "203.0"

      assert open_post(%{ctx | ip: address()}, "tools/list").status == 200
    end

    test "a refused call counts two against its address", ctx do
      for _n <- 1..10 do
        conn = open_post(ctx, "tools/call", %{"name" => "no-such-tool", "arguments" => %{}})
        assert {200, %{"isError" => true}} = hub_answer(conn)
      end

      assert open_post(ctx, "tools/list").status == 429
      assert open_post(%{ctx | ip: address()}, "tools/list").status == 200
      assert OpenLimits.this_minute(ctx.mcp.id) == 11
    end

    test "a closed site's request is counted by its address before it is refused", ctx do
      key = OpenLimits.keys().node_address
      MishkaCmsCore.Settings.put(key, 2)
      on_exit(fn -> MishkaCmsCore.Settings.put(key, nil) end)
      close_site!(ctx.site.id, ctx.master)

      for opts <- [[], [token: "garbage"]] do
        ctx = %{ctx | ip: address()}

        for _n <- 1..2,
            do:
              assert({404, _missing} = ctx |> open_post("tools/list", %{}, opts) |> hub_answer())

        assert open_post(ctx, "tools/list", %{}, opts).status == 429
      end
    end

    test "the MCP's own limit holds across many addresses", ctx do
      {:ok, _} =
        ctx.mcp
        |> Ash.Changeset.for_update(:edit, %{calls_a_minute: 3, calls_a_minute_each: 3},
          actor: ctx.admin,
          tenant: ctx.mcp.site_id
        )
        |> Ash.update()

      for _n <- 1..3, do: assert(open_post(%{ctx | ip: address()}, "tools/list").status == 200)
      assert open_post(%{ctx | ip: address()}, "tools/list").status == 429
    end

    test "GET and DELETE of an open address are 405", ctx do
      for method <- [:get, :delete] do
        conn =
          Phoenix.ConnTest.dispatch(
            conn(ctx),
            Application.fetch_env!(:mishka_cms_core, :endpoint),
            method,
            "/mcp/board",
            nil
          )

        assert conn.status == 405
      end
    end

    test "a body over sixteen kilobytes is 413", ctx do
      big = String.duplicate("a", 17_000)

      body =
        JSON.encode!(%{
          "jsonrpc" => "2.0",
          "id" => 1,
          "method" => "tools/list",
          "params" => %{"x" => big}
        })

      conn = raw(ctx, body, [{"content-type", "application/json"}])
      assert conn.status == 413
    end

    test "a JSON body that does not parse is the Parse error -32700 with id null", ctx do
      {conn, log} =
        ExUnit.CaptureLog.with_log(fn ->
          raw(ctx, ~s({"jsonrpc": "2.0", "id": 1,), [{"content-type", "application/json"}])
        end)

      assert {400, %{"jsonrpc" => "2.0", "id" => nil, "error" => %{"code" => -32_700}}} =
               hub_answer(conn)

      assert log |> String.split("open MCP message refused: The body is not JSON.") |> length() ==
               2
    end

    test "a body that is not JSON is 415, and a batch 400", ctx do
      assert raw(ctx, "hello", [{"content-type", "text/plain"}]).status in [400, 415]

      batch = ~s([{"jsonrpc":"2.0","id":1,"method":"tools/list"}])
      assert raw(ctx, batch, [{"content-type", "application/json"}]).status == 400
    end

    test "a message with a key the spec does not name is a JSON-RPC error that names it", ctx do
      body =
        JSON.encode!(%{
          "jsonrpc" => "2.0",
          "id" => 7,
          "method" => "tools/list",
          "params" => %{"limit" => 5},
          "status" => "draft"
        })

      conn = raw(ctx, body, [{"content-type", "application/json"}])

      assert {400, %{"id" => 7, "error" => %{"code" => -32_600, "message" => message}}} =
               hub_answer(conn)

      assert message == "status is not taken here."

      body =
        JSON.encode!(%{
          "jsonrpc" => "2.0",
          "id" => 8,
          "method" => "tools/list",
          "params" => %{"limit" => 5}
        })

      assert {400,
              %{
                "id" => 8,
                "error" => %{"code" => -32_602, "message" => "params.limit is not taken here."}
              }} =
               ctx |> raw(body, [{"content-type", "application/json"}]) |> hub_answer()
    end

    test "a fixed tool's arguments are its flat schema's: an unknown key or a long text fails",
         ctx do
      first = OpenLog.minute()

      for {name, arguments, named} <- [
            {"find_tools", %{"text" => "notices", "filter" => %{}}, "filter is not taken here."},
            {"find_tools", %{"text" => String.duplicate("t", 201)},
             "text is at most 200 letters."},
            {"describe_tool", %{}, "name is missing."},
            {"call_tool", %{"name" => "board-notices", "arguments" => "x"},
             "arguments is a JSON object."}
          ] do
        message =
          ctx
          |> open_post("tools/call", %{"name" => name, "arguments" => arguments})
          |> refused_text()

        assert message =~ named
      end

      refused =
        Enum.sum(for at <- first..OpenLog.minute()//1, do: OpenLog.counts(ctx.mcp.id, at).refused)

      assert refused == 4

      rows =
        HubCall
        |> Ash.read!(authorize?: false, tenant: ctx.site.id)
        |> Enum.filter(&(&1.reason == "invalid"))

      assert [%HubCall{outcome: :refused, client_id: nil} = row | _one_a_minute] = rows
      assert HubCall.refusal(row) =~ "filter is not taken here."
    end

    test "an own tool's limit over its page size or a key beside input is named, and nothing runs",
         ctx do
      notice!(ctx.site.id)
      most = Call.limit()

      for {arguments, named} <- [
            {%{"limit" => 500}, "limit must be a whole number from 1 to #{most}."},
            {%{"limit" => 0}, "limit must be a whole number from 1 to #{most}."},
            {%{"input" => %{"language" => "en"}, "status" => "draft"}, "does not take status"}
          ] do
        message =
          ctx
          |> open_post("tools/call", %{"name" => "board-notices", "arguments" => arguments})
          |> refused_text()

        assert message =~ named
      end
    end

    test "a foreign Origin is 403", ctx do
      conn =
        ctx
        |> conn()
        |> put_req_header("origin", "https://evil.example")
        |> call_hub(nil, "board", "tools/list")

      assert conn.status == 403
    end

    test "a master's key is not read: it gets the stranger's answer", ctx do
      key = hub_key!(group: "content", actor: ctx.admin, tenant: ctx.site.id)

      conn = open_post(ctx, "tools/list", %{}, token: key.__metadata__.token)
      assert {200, %{"tools" => tools}} = hub_answer(conn)
      refute Enum.any?(tools, &(&1["name"] == "lua_eval"))

      assert {200, %{"tools" => same}} =
               ctx |> open_post("tools/list", %{}, token: "garbage") |> hub_answer()

      assert Enum.map(same, & &1["name"]) == Enum.map(tools, & &1["name"])
    end

    test "the OAuth metadata of an open address is 404", ctx do
      conn = get(conn(ctx), "/.well-known/oauth-protected-resource/mcp/board")
      assert conn.status == 404
    end
  end
end
