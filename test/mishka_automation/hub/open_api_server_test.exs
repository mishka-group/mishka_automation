# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.OpenApiServerTest do
  @moduledoc """
  A service with an OpenAPI description as an outside server of the hub (the kind `openapi`,
  ADR 0083), against a stand-in (`MishkaAutomation.Test.OutsideApi`): a site admin or a master adds
  it, its description is read into tools, and those are listed, asked about, confirmed and called
  through the hub's own door, on its site only. The key reaches the service's address and nothing
  else.
  """
  use MishkaAutomation.Test.Case, async: true

  import ExUnit.CaptureLog

  alias MishkaAutomation.Hub.{Call, Catalog, Servers}
  alias MishkaAutomation.Hub.Page.ToolInputs
  alias MishkaAutomation.{HubCall, HubServer, Scope, Tools, Wait}
  alias MishkaAutomation.Test.{Engine, HubLua, OutsideApi, OutsideServer}
  alias MishkaCmsCore.Install.Extensions

  # Put together from parts, so no scanner reads it as a real one.
  @key "sk_" <> "shop_41bd" <> "77e0"

  setup :automation_site

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    %{api: OutsideApi.start!()}
  end

  defp add(ctx, attrs, options \\ nil) do
    HubServer
    |> Ash.Changeset.for_create(:add, OutsideApi.attrs(ctx.api, attrs), options || opts(ctx))
    |> Ash.create()
  end

  # Added, and read by the job that follows.
  defp added!(ctx, attrs \\ %{}) do
    {:ok, server} = add(ctx, attrs)
    Engine.drain()
    row(server)
  end

  defp row(server), do: Ash.get!(HubServer, server.id, authorize?: false, tenant: server.site_id)

  defp act!(server, action, ctx, input \\ %{}),
    do: server |> Ash.Changeset.for_update(action, input, opts(ctx)) |> Ash.update!()

  defp keyed, do: %{auth: "key", key_header: "X-API-Key", key: @key}
  defp caller(ctx), do: HubLua.caller(ctx.admin, ctx.site.id, read_only: false)

  defp heard do
    receive do
      {:outside_api, request} -> [request | heard()]
    after
      0 -> []
    end
  end

  defp messages(%{errors: errors}), do: Enum.map_join(errors, " ", &Exception.message/1)

  # The service lists one search, with a filter of `fields` fields.
  defp search!(ctx, fields) do
    filter = %{
      "name" => "filter",
      "in" => "query",
      "style" => "deepObject",
      "schema" => %{
        "type" => "object",
        "properties" =>
          Map.new(1..fields, &{"f#{&1}", %{"type" => "string", "title" => "Field #{&1}"}})
      }
    }

    search = %{"operationId" => "findOrders", "parameters" => [filter]}

    OutsideApi.set!(
      ctx.api,
      :description,
      OutsideApi.description(%{"/orders" => %{"get" => search}})
    )

    act!(ctx.server, :refresh, ctx)
    :ok
  end

  defp tool!(ctx, name),
    do: ctx.site.id |> Servers.site_tools() |> Enum.find(&(&1.name == name))

  describe "adding a service" do
    test "reads its description into tools of the site, in the service's own words", ctx do
      server = added!(ctx)

      assert %{health: health, last_error: nil, failures: 0} = server
      assert health in [:healthy, :slow]

      assert ["listOrders", "createOrder", "removeOrder", "readOrder"] |> Enum.sort() ==
               server.tools |> Enum.map(& &1["name"]) |> Enum.sort()

      assert %{
               "title" => "Shop API",
               "version" => "1.4.0",
               "openapi" => "3.1.0",
               "listed" => 4,
               "left" => 0,
               "names" => []
             } = server.spec_facts

      assert %{source: "Outside: Shop", default: :ask, risk: :outside, summary: summary} =
               Tools.of("outside:shop:listorders", ctx.site.id)

      assert summary =~ "In the words of the outside server Shop: GET /orders. Lists the orders"

      assert [%{method: "GET", host: "docs.shop.example", path: "/openapi.json"}] = heard()
    end

    test "is a master's too, for a site they name; another site has none of it", ctx do
      other = automation_site(%{})

      {:ok, server} =
        add(ctx, %{}, actor: create_user_with_permissions!(["*"], []), tenant: ctx.site.id)

      Engine.drain()

      assert length(row(server).tools) == 4
      assert Servers.site_tools(ctx.site.id) != []
      assert Servers.site_tools(other.site.id) == []

      assert {:ok, []} = Ash.read(HubServer, opts(other))
      assert {:error, _forbidden} = add(ctx, %{}, opts(ctx, other.admin))
    end

    test "is refused with a sentence when an address is missing, in the clear or inside", ctx do
      for {attrs, said} <- [
            {%{spec: nil}, "Give the address of its OpenAPI file."},
            {%{spec: "http://docs.shop.example/openapi.json"}, "Only https"},
            {%{spec: "https://10.0.0.7/openapi.json"}, "inside your own network"},
            {%{spec: "https://me:word@docs.shop.example/a"}, "names a host"},
            {%{url: "https://127.0.0.1/v2"}, "inside your own network"},
            {%{auth: "oauth"}, "Not yet for an API"}
          ] do
        assert {:error, error} = add(ctx, attrs)
        assert messages(error) =~ said
      end

      assert heard() == []
    end

    test "keeps an address of another alphabet as DNS writes it", ctx do
      {:ok, server} = add(ctx, %{spec: "https://bücher.example/openapi.json"})
      assert server.spec == "https://xn--bcher-kva.example/openapi.json"
    end
  end

  describe "reading the description" do
    test "is refused at an address inside the network, also behind a redirect", ctx do
      server = added!(ctx, %{spec: "https://inside.shop.example/openapi.json"})
      assert %{health: :unreachable, tools: []} = server
      assert server.last_error =~ "inside"

      OutsideApi.set!(ctx.api, :described, fn _request ->
        {302, [{"location", "https://inside.shop.example/openapi.json"}], ""}
      end)

      server = server |> act!(:edit, ctx, %{spec: ctx.api.spec})
      Engine.drain()
      assert %{health: :unreachable, tools: []} = row(server)
      refute Enum.any?(heard(), &String.starts_with?(&1.host, "inside."))
    end

    test "carries the key only to the service's own scheme, host and port", ctx do
      added!(ctx, keyed())
      assert [%{host: "docs.shop.example", headers: headers}] = heard()
      refute headers |> Map.values() |> Enum.any?(&(&1 =~ @key))

      home = "https://api.shop.example/openapi.json"
      api = OutsideApi.start!(spec: home)
      added!(%{ctx | api: api}, Map.merge(keyed(), %{name: "Home", prefix: "home"}))
      assert [%{host: "api.shop.example", headers: %{"x-api-key" => @key}}] = heard()

      OutsideApi.set!(api, :described, fn _request ->
        {302, [{"location", "https://files.shop.example/openapi.json"}], ""}
      end)

      HubServer
      |> Ash.read!(opts(ctx))
      |> Enum.find(&(&1.prefix == "home"))
      |> act!(:refresh, ctx)

      assert [%{host: "api.shop.example"}, %{host: "files.shop.example", headers: headers}] =
               heard()

      refute headers |> Map.values() |> Enum.any?(&(&1 =~ @key))

      near = "https://api.shop.example:8443/openapi.json"
      api = OutsideApi.start!(spec: near)
      added!(%{ctx | api: api}, Map.merge(keyed(), %{name: "Near", prefix: "near"}))
      assert [%{port: 8443, headers: headers}] = heard()
      refute is_map_key(headers, "x-api-key")
    end

    test "the same text again keeps the same tools; a new one brings its own", ctx do
      server = added!(ctx)
      again = act!(server, :refresh, ctx)
      assert again.tools == server.tools
      assert again.spec_facts == server.spec_facts
      assert DateTime.compare(again.tools_read_at, server.tools_read_at) == :gt
      assert length(heard()) == 2

      OutsideApi.set!(ctx.api, :description, OutsideApi.description(OutsideApi.many(2)))
      assert %{tools: [_one, _two], spec_facts: %{"listed" => 2}} = act!(again, :refresh, ctx)
    end

    test "a service that names its text is asked for a changed one only", ctx do
      text = JSON.encode!(OutsideApi.description())

      OutsideApi.set!(ctx.api, :described, fn request ->
        case request.headers["if-none-match"] do
          "\"one\"" -> {304, ""}
          _none_or_another -> {200, [{"etag", "\"one\""}], text}
        end
      end)

      server = added!(ctx)
      assert [%{headers: headers}] = heard()
      refute is_map_key(headers, "if-none-match")

      again = act!(server, :refresh, ctx)
      assert [%{headers: %{"if-none-match" => "\"one\""}}] = heard()
      assert %{last_error: nil, tools: tools, spec_facts: facts} = again
      assert {tools, facts} == {server.tools, server.spec_facts}

      # Other picks make other tools of the same text, so it is read once more.
      act!(again, :pick, ctx, %{drop: ["removeOrder"]})
      Engine.drain()
      assert [%{headers: headers}] = heard()
      refute is_map_key(headers, "if-none-match")
      assert length(row(server).tools) == 3
    end

    test "a name of the text that is no header is not sent back", ctx do
      server = added!(ctx)

      for {tag, number} <-
            Enum.with_index(["one", "\"a b\"", "\"" <> String.duplicate("a", 300) <> "\""], 1) do
        text = JSON.encode!(OutsideApi.description(OutsideApi.many(number)))
        OutsideApi.set!(ctx.api, :described, fn _request -> {200, [{"etag", tag}], text} end)
        act!(server, :refresh, ctx)
        act!(row(server), :refresh, ctx)
        refute Enum.any?(heard(), &is_map_key(&1.headers, "if-none-match"))
      end
    end

    test "one that is none, moved or too long is a sentence, and the tools stay", ctx do
      server = added!(ctx)

      for {described, said} <- [
            {{200, "<html>"}, "There is no OpenAPI description at this address"},
            {{404, "gone"}, "The address of the OpenAPI file answered HTTP 404."},
            {{200, String.duplicate("a", 16 * 1024 * 1024 + 1)}, "larger than"}
          ] do
        OutsideApi.set!(ctx.api, :described, fn _request -> described end)
        read = act!(server, :refresh, ctx)
        assert read.last_error =~ said
        assert read.tools == server.tools
      end
    end

    test "one that would fill the memory is stopped, and the tools stay", ctx do
      server = added!(ctx)
      many = String.duplicate(~s({"a":1},), 1_300_000)
      text = ~s({"openapi":"3.1.0","paths":{},"x":[) <> many <> "1]}"
      OutsideApi.set!(ctx.api, :described, fn _request -> {200, [], text} end)

      assert %{last_error: error, tools: tools} = act!(server, :refresh, ctx)
      assert error =~ "too much memory or time to read"
      assert tools == server.tools
    end

    test "one whose tools would repeat a long text without end is stopped too", ctx do
      server = added!(ctx)
      long = String.duplicate("words ", 35_000)

      text = """
      openapi: 3.1.0
      x: &long "\\0#{long}"
      paths:
        /orders:
          get:
            operationId: listOrders
            parameters:
              - name: sort
                in: query
                schema: {enum: [#{Enum.map_join(1..2_000, ", ", fn _one -> "*long" end)}]}
      """

      OutsideApi.set!(ctx.api, :described, fn _request -> {200, [], text} end)

      assert %{last_error: error, tools: tools} = act!(server, :refresh, ctx)
      assert error =~ "too much memory or time to read"
      assert tools == server.tools
    end

    test "whose address has a query of its own sends each name of it once", ctx do
      paths = %{
        "/orders" => %{
          "get" => %{
            "operationId" => "listOrders",
            "parameters" => [
              %{"name" => "edition", "in" => "query"},
              %{"name" => "filter", "in" => "query", "schema" => %{"type" => "object"}}
            ]
          }
        }
      }

      OutsideApi.set!(ctx.api, :description, OutsideApi.description(paths))
      server = added!(ctx, %{url: ctx.api.url <> "?edition=2"})
      assert server.spec_facts["typed"] == ["edition"]
      heard()

      call = fn filter ->
        Call.run(caller(ctx), "outside:shop:listorders", %{"filter" => filter}, asked: true)
      end

      assert {:ok, _answer} = call.(%{"status" => "open"})
      assert [%{query: "edition=2&status=open"}] = heard()

      assert {:failed, sentence} = call.(%{"edition" => "9"})
      assert sentence =~ "The address of the service already says edition"
      assert heard() == []
    end

    test "with more than 50 operations gives no tool; one that grew keeps what it gave", ctx do
      OutsideApi.set!(ctx.api, :description, OutsideApi.description(OutsideApi.many(60)))
      server = added!(ctx)
      assert %{tools: [], last_error: nil, spec_facts: %{"listed" => 60, "left" => 0}} = server

      OutsideApi.set!(ctx.api, :description, OutsideApi.description(OutsideApi.many(50)))
      server = act!(server, :refresh, ctx)
      assert length(server.tools) == 50

      OutsideApi.set!(ctx.api, :description, OutsideApi.description(OutsideApi.many(60)))
      server = act!(server, :refresh, ctx)
      assert length(server.tools) == 50
      assert server.spec_facts["listed"] == 60
    end

    test "lists each operation with why it is no tool, on no read that does not ask for it",
         ctx do
      paths = %{
        "/a" => %{
          "get" => %{"operationId" => "good", "summary" => "Good"},
          "post" => %{"operationId" => "old", "deprecated" => true}
        }
      }

      OutsideApi.set!(ctx.api, :description, OutsideApi.description(paths))
      server = added!(ctx)

      assert %Ash.NotLoaded{} = server.offered
      assert %{"left" => 1, "reasons" => [%{"name" => "old", "why" => "old"}]} = server.spec_facts

      assert %{offered: [%{"name" => "good", "left" => nil}, %{"name" => "old", "left" => "old"}]} =
               Ash.load!(server, :offered, authorize?: false)
    end

    test "costs one update more than a check of the row, and its tools one read", ctx do
      server = added!(ctx)
      {_tools, asked} = queries(fn -> Servers.site_tools(ctx.site.id) end)
      assert Enum.count(asked, &(&1 == "mishka_automation_hub_servers")) == 1

      {_read, asked} = queries(fn -> act!(server, :refresh, ctx) end)
      assert Enum.count(asked, &(&1 == "mishka_automation_hub_servers")) <= 2
    end
  end

  describe "calling an operation" do
    setup ctx do
      server = added!(ctx, keyed())
      heard()
      %{server: server}
    end

    test "a change asks a person first and runs once after the yes, with the key", ctx do
      assert {:asked, %{call: call, card: card}} =
               Call.run(caller(ctx), "outside:shop:createorder", %{"sku" => "a-1", "count" => 2})

      assert heard() == []

      {:ok, _answered} =
        Wait
        |> Ash.get!(card, opts(ctx))
        |> Scope.update(:answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

      assert {:ok, %{"answer" => answer}} = Call.status(caller(ctx), call)
      assert %{"from" => "outside:shop", "server" => "Shop", "error" => false} = answer
      assert answer["data"] == %{"ok" => true}

      assert [request] = heard()
      assert %{method: "POST", host: "api.shop.example", path: "/v2/orders"} = request
      assert request.headers["x-api-key"] == @key
      assert JSON.decode!(request.body) == %{"sku" => "a-1", "count" => 2}
    end

    test "a call its schema refuses is refused at once, and no person is asked", ctx do
      for {args, sentences} <- [
            {%{"body" => %{"sku" => "a-1"}}, ["sku is required", "body is not taken here"]},
            {%{"sku" => "a-1", "body" => %{}}, ["body is not taken here"]},
            {%{"sku" => "a-1", "count" => "two"}, ["count must be a whole number"]}
          ] do
        assert {:refused, {:invalid, said, _table}} =
                 Call.run(caller(ctx), "outside:shop:createorder", args)

        for sentence <- sentences, do: assert(unmarked(said) =~ sentence)
      end

      assert Ash.count!(Wait, opts(ctx)) == 0
      assert heard() == []

      assert {:asked, _card} =
               Call.run(caller(ctx), "outside:shop:createorder", %{"sku" => "a", "count" => nil})
    end

    test "a read asks until a person of the site confirms it, then runs alone", ctx do
      name = "outside:shop:listorders"
      assert {:asked, _card} = Call.run(caller(ctx), name, %{"status" => "open"})
      assert heard() == []

      :ok = OutsideServer.confirm!(name, ctx.admin, ctx.site.id)
      assert {:ok, %{"answer" => _answer}} = Call.run(caller(ctx), name, %{"status" => "open"})
      assert [%{method: "GET", path: "/v2/orders", query: "status=open"}] = heard()

      # The same operation at another path is another request, which nobody confirmed.
      moved = %{
        "/all" => %{"get" => %{"operationId" => "listOrders", "summary" => "Lists the orders"}}
      }

      OutsideApi.set!(ctx.api, :description, OutsideApi.description(moved))
      act!(ctx.server, :refresh, ctx)
      assert {:asked, _card} = Call.run(caller(ctx), name, %{})
      assert Enum.all?(heard(), &(&1.host == "docs.shop.example"))
    end

    test "a shortened input says so, is held to its kind, and a hidden change asks again", ctx do
      name = "outside:shop:findorders"
      :ok = search!(ctx, 3_000)
      :ok = OutsideServer.confirm!(name, ctx.admin, ctx.site.id)
      heard()

      assert [%{name: "filter", schema: filter}] = ToolInputs.of(tool!(ctx, name))
      assert ToolInputs.said(filter) =~ "Its fields are not listed here."

      assert {:ok, _answer} = Call.run(caller(ctx), name, %{"filter" => %{"f1" => "a"}})
      assert [%{query: "filter%5Bf1%5D=a"}] = heard()
      refused = Call.run(caller(ctx), name, %{"filter" => "a"})
      assert unmarked(inspect(refused)) =~ "filter must be an object"
      assert heard() == []

      :ok = search!(ctx, 3_001)
      heard()
      assert {:asked, _card} = Call.run(caller(ctx), name, %{"filter" => %{"f1" => "a"}})
      assert heard() == []
    end

    test "a removal is a permanent change", ctx do
      assert %{risk: :permanent} = Tools.of("outside:shop:removeorder", ctx.site.id)
    end

    test "is found by a word of it, and says what it takes", ctx do
      assert "outside:shop:createorder" in (caller(ctx)
                                            |> Catalog.for("all")
                                            |> Enum.map(& &1.name))

      assert Tools.needed("outside:shop:createorder", ctx.site.id) == ["sku"]
    end

    test "the same key twice runs the service once", ctx do
      call = fn ->
        Call.run(caller(ctx), "outside:shop:createorder", %{"sku" => "a"},
          asked: true,
          key: "one"
        )
      end

      assert {:ok, %{"answer" => _answer} = said} = call.()
      assert {:ok, ^said} = call.()
      assert [_once] = heard()
    end

    test "the service's own refusal is an answer; a refused sign-in is a sentence", ctx do
      call = fn ->
        Call.run(caller(ctx), "outside:shop:createorder", %{"sku" => "a"}, asked: true)
      end

      OutsideApi.set!(ctx.api, :answer, fn _request -> {422, %{"error" => "no such sku"}} end)
      assert {:ok, %{"answer" => %{"error" => true, "text" => text}}} = call.()
      assert text =~ "HTTP 422"
      assert text =~ "no such sku"
      assert %{failures: 0} = row(ctx.server)

      OutsideApi.set!(ctx.api, :answer, fn _request -> {401, "secret words"} end)
      assert {:failed, sentence} = call.()
      refute sentence =~ "secret words"
      assert sentence =~ "sign"
    end

    test "a refused key is told on the row until a call works or it has a new key", ctx do
      {:ok, server} =
        ctx.server
        |> Ash.Changeset.for_update(:edit, keyed(), actor: ctx.admin, tenant: ctx.site.id)
        |> Ash.update()

      Engine.drain()

      call = fn status ->
        OutsideApi.set!(ctx.api, :answer, fn _request -> {status, %{}} end)
        Call.run(caller(ctx), "outside:shop:createorder", %{"sku" => "a"}, asked: true)
      end

      assert {:ok, _answer} = call.(200)
      assert %{refused_at: nil} = row(server)
      assert {:failed, _sentence} = call.(401)
      assert %{refused_at: %DateTime{} = at, health: :healthy, failures: 0} = row(server)
      assert {:failed, _sentence} = call.(403)
      assert %{refused_at: ^at} = act!(row(server), :refresh, ctx)
      assert {:ok, _answer} = call.(200)
      assert %{refused_at: nil} = row(server)

      assert {:failed, _sentence} = call.(401)

      server
      |> row()
      |> Ash.Changeset.for_update(:rotate_key, %{key: @key <> "2"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      assert %{refused_at: nil} = row(server)
    end

    test "a value that would leave its place is said to the caller, and counts for nothing",
         ctx do
      assert {:failed, sentence} =
               Call.run(caller(ctx), "outside:shop:readorder", %{"id" => "../admin"}, asked: true)

      assert sentence =~ "id is needed, as one part of the address"
      assert heard() == []
      assert %{failures: 0, last_error: nil} = row(ctx.server)
    end

    test "a service that fails turns itself off, and says so at once", ctx do
      ref = watch_telemetry([Servers.health_event()])
      OutsideApi.set!(ctx.api, :answer, fn _request -> {500, "trace"} end)

      call = fn ->
        Call.run(caller(ctx), "outside:shop:createorder", %{"sku" => "a"}, asked: true)
      end

      for _time <- 1..ctx.server.stop_after, do: assert({:failed, _sentence} = call.())

      stop_after = ctx.server.stop_after
      assert_receive {_event, ^ref, %{failures: ^stop_after}, %{to: :unreachable}}
      heard()
      assert {:failed, "This server is off" <> _rest} = call.()
      assert heard() == []
    end

    test "the key is in no answer, row, broadcast or log line", ctx do
      OutsideApi.set!(ctx.api, :answer, fn request ->
        {500, "you sent " <> request.headers["x-api-key"]}
      end)

      log =
        capture_log(fn ->
          assert {:failed, sentence} =
                   Call.run(caller(ctx), "outside:shop:createorder", %{"sku" => "a"}, asked: true)

          refute sentence =~ @key
        end)

      refute log =~ @key

      Phoenix.PubSub.subscribe(
        MishkaCmsCore.PubSub,
        "automation:hub_servers:#{ctx.site.id}:created"
      )

      added!(ctx, Map.merge(keyed(), %{name: "Again", prefix: "again"}))
      assert_receive %Phoenix.Socket.Broadcast{payload: payload}
      refute inspect(payload, limit: :infinity, printable_limit: :infinity) =~ @key

      rows = [row(ctx.server) | Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)]
      refute inspect(rows, limit: :infinity, printable_limit: :infinity) =~ @key
    end
  end

  test "an edit to another kind leaves nothing of the description", ctx do
    server = ctx |> added!() |> act!(:edit, ctx, %{kind: "mcp"})

    assert %{spec: nil, spec_facts: nil, offered: []} =
             Ash.load!(server, :offered, authorize?: false)
  end

  test "a new address asks for the key again", ctx do
    server = added!(ctx, keyed())

    assert {:error, error} =
             server
             |> Ash.Changeset.for_update(:edit, %{url: "https://api.other.example/v2"}, opts(ctx))
             |> Ash.update()

    assert messages(error) =~ "key"
  end
end
