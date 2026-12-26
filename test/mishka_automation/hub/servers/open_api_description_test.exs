# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.OpenApi.DescriptionTest do
  @moduledoc """
  Reading an OpenAPI description into tools (`MishkaAutomation.Hub.Servers.OpenApi.Description`):
  the same service in JSON 3.0 and YAML 3.1 gives the same tools; an input lands where the recipe
  says; schemas that name each other end; what cannot be a tool is left out with its reason; and
  a hostile text makes no atom, no huge answer and no second request.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.Hub.Servers.{Definition, OpenApi.Description}

  @fixtures Path.expand("../../../support/fixtures/openapi", __DIR__)
  @url "https://api.shop.example/v2"

  defp fixture(name, type), do: @fixtures |> Path.join(name) |> File.read!() |> read(type: type)

  defp read(document, opts \\ [])

  defp read(%{} = document, opts), do: document |> JSON.encode!() |> read(opts)

  defp read(text, opts),
    do:
      Description.read(
        text,
        Keyword.merge([url: @url, spec: "https://docs.shop.example/api.json"], opts)
      )

  defp document(paths, more \\ %{}),
    do:
      Map.merge(
        %{
          "openapi" => "3.0.3",
          "info" => %{"title" => "Shop", "version" => "1"},
          "paths" => paths
        },
        more
      )

  defp one(operation, more \\ %{}), do: document(%{"/orders" => %{"post" => operation}}, more)

  defp tools(document, opts \\ []) do
    {:ok, read} = read(document, opts)
    Description.tools(read, :all)
  end

  defp tool(document, opts \\ []) do
    {[tool], []} = tools(document, opts)
    tool
  end

  defp inputs(tool), do: tool["inputSchema"]["properties"]

  defp left(document, opts \\ []) do
    {:ok, read} = read(document, opts)
    for %{left: why} when is_binary(why) <- read.operations, do: why
  end

  defp json_body(schema),
    do: %{"requestBody" => %{"content" => %{"application/json" => %{"schema" => schema}}}}

  defp needed(operation), do: put_in(operation, ["requestBody", "required"], true)

  # Lists its orders, with a filter that names `fields` fields of parts that name each other.
  defp filtered(fields, more \\ %{}) do
    part = fn n -> %{"type" => "string", "description" => "Field #{n} of an order."} end

    parts = %{
      "Filter" => %{
        "type" => "object",
        "description" => "Only the orders that fit.",
        "properties" =>
          Map.new(1..fields, &{"f#{&1}", part.(&1)})
          |> Map.merge(%{"and" => %{"$ref" => "#/components/schemas/Filter"}})
          |> Map.merge(more)
      }
    }

    filter = %{
      "name" => "filter",
      "in" => "query",
      "style" => "deepObject",
      "schema" => %{"$ref" => "#/components/schemas/Filter"}
    }

    list = %{"parameters" => [filter, parameter("page", "query"), parameter("sort", "query")]}
    document(%{"/orders" => %{"get" => list}}, %{"components" => %{"schemas" => parts}})
  end

  defp parameter(name, place, more \\ %{}),
    do: Map.merge(%{"name" => name, "in" => place, "schema" => %{"type" => "string"}}, more)

  describe "one service" do
    test "gives the same tools as JSON 3.0 and as YAML 3.1" do
      {:ok, json} = fixture("shop-3.0.json", "application/json")
      {:ok, yaml} = fixture("shop-3.1.yml", "text/plain")

      assert Description.tools(json, :all) == Description.tools(yaml, :all)
      assert Map.delete(json.facts, :openapi) == Map.delete(yaml.facts, :openapi)
      assert {json.facts.openapi, yaml.facts.openapi} == {"3.0.3", "3.1.0"}

      assert %{title: "Shop", version: "1.4.0", listed: 4, left: 0, names: [], asks: "X-API-Key"} =
               json.facts
    end

    test "each tool builds, says its method and path, and carries the recipe of its request" do
      {:ok, read} = fixture("shop-3.0.json", nil)
      {tools, []} = Description.tools(read, :all)

      assert {^tools, []} = Definition.split(tools)
      by_name = Map.new(tools, &{&1["name"], &1})

      assert Enum.sort(Map.keys(by_name)) ==
               ["createOrder", "get_orders_orderid", "listOrders", "removeOrder"]

      assert by_name["listOrders"]["annotations"] == %{"readOnlyHint" => true}
      assert by_name["removeOrder"]["annotations"] == %{"destructiveHint" => true}
      assert by_name["createOrder"]["annotations"] == %{}

      assert by_name["createOrder"]["description"] ==
               "POST /orders. Creates an order and holds its items."

      assert by_name["createOrder"]["_meta"]["mishka/request"] == %{
               "method" => "post",
               "path" => "/orders",
               "in" => %{"items" => "body", "note" => "body"},
               "body" => "json",
               "type" => "application/json"
             }

      assert by_name["listOrders"]["_meta"]["mishka/request"]["in"] == %{
               "page" => "query",
               "status" => "query"
             }
    end

    test "an operation's parameter wins over its path's, and a path's is always needed" do
      {:ok, read} = fixture("shop-3.0.json", nil)
      {[tool], []} = Description.tools(read, ["get_orders_orderid"])
      schema = tool["inputSchema"]

      assert schema["required"] == ["orderId"]
      assert schema["properties"]["X-Trace"]["description"] == "The operation's own."
      assert schema["properties"]["orderId"] == %{"type" => "integer"}
    end

    test "a schema that names itself ends, once under $defs; what the service fills in is no input" do
      {:ok, read} = fixture("shop-3.0.json", nil)
      {[tool], []} = Description.tools(read, ["createOrder"])

      assert %{
               "required" => ["items"],
               "properties" => %{
                 "items" => %{"type" => "array", "items" => %{"$ref" => "#/$defs/Item"}},
                 "note" => %{"type" => ["string", "null"]}
               },
               "$defs" => %{
                 "Item" => %{
                   "properties" => %{"goes_with" => %{"items" => %{"$ref" => "#/$defs/Item"}}}
                 }
               }
             } = tool["inputSchema"]

      refute is_map_key(tool["inputSchema"]["properties"], "id")
    end
  end

  describe "a body" do
    test "that is no plain object is one input, body" do
      for schema <- [
            %{"type" => "array", "items" => %{"type" => "string"}},
            %{
              "oneOf" => [%{"type" => "string"}, %{"type" => "integer"}],
              "properties" => %{"a" => %{}}
            }
          ] do
        tool = schema |> json_body() |> one() |> tool()
        assert Map.keys(tool["inputSchema"]["properties"]) == ["body"]
        assert %{"body" => "whole", "in" => %{"body" => "body"}} = tool["_meta"]["mishka/request"]
      end
    end

    test "with a property that has a parameter's name is one input too" do
      operation =
        %{"type" => "object", "properties" => %{"id" => %{}, "body" => %{}}}
        |> json_body()
        |> Map.put("parameters", [parameter("id", "query"), parameter("body", "query")])

      assert %{"in" => %{"id" => "query", "body" => "query", "request_body" => "body"}} =
               tool(one(operation))["_meta"]["mishka/request"]
    end

    test "that is a form is sent as one, and JSON is taken before it" do
      form = %{
        "schema" => %{"type" => "object", "properties" => %{"code" => %{"type" => "string"}}}
      }

      content = %{"application/x-www-form-urlencoded" => form}
      with_json = Map.put(content, "application/merge-patch+json", form)

      assert %{"body" => "form"} =
               tool(one(%{"requestBody" => %{"content" => content}}))["_meta"]["mishka/request"]

      assert %{"body" => "json", "type" => "application/merge-patch+json"} =
               tool(one(%{"requestBody" => %{"content" => with_json}}))["_meta"]["mishka/request"]
    end
  end

  describe "a query parameter" do
    test "says how a list or an object of it is written" do
      parameters = [
        parameter("a", "query"),
        parameter("b", "query", %{"explode" => false}),
        parameter("c", "query", %{"style" => "pipeDelimited"}),
        parameter("d", "query", %{"style" => "spaceDelimited", "explode" => true}),
        parameter("e", "query", %{"style" => "deepObject"}),
        %{
          "name" => "f",
          "in" => "query",
          "content" => %{"application/json" => %{"schema" => %{}}}
        }
      ]

      assert tool(one(%{"parameters" => parameters}))["_meta"]["mishka/request"]["in"] == %{
               "a" => "query",
               "b" => "query_comma",
               "c" => "query_pipe",
               "d" => "query",
               "e" => "query_deep",
               "f" => "query_json"
             }
    end
  end

  test "a header the hub sets itself is no input, whatever its letters; the key's own among them" do
    names = ~w(Authorization cookie HOST Content-Length Transfer-Encoding Proxy-Authorization
               X-Api-Key X-HTTP-Method-Override) ++ ["X Bad", "X-Bad\r\nHost"]

    operation = %{
      "parameters" => [parameter("X-Trace", "header") | Enum.map(names, &parameter(&1, "header"))]
    }

    assert tool(one(operation), header: "X-API-Key")["_meta"]["mishka/request"]["in"] ==
             %{"X-Trace" => "header"}
  end

  test "a query input the service's address already gives a value to is left out, and said" do
    parameters =
      for name <- ["api-version", "shop", "shop[id]", "page"], do: parameter(name, "query")

    document = document(%{"/orders" => %{"get" => %{"parameters" => parameters}}})
    address = @url <> "?api%2Dversion=2&shop%5Bname%5D=a"

    assert Map.keys(inputs(tool(document, url: address))) == ["page"]
    assert {:ok, %{facts: %{typed: typed}}} = read(document, url: address)
    assert Enum.sort(typed) == ["api-version", "shop", "shop[id]"]

    assert map_size(inputs(tool(document))) == 4
    assert {:ok, %{facts: %{typed: []}}} = read(document)
  end

  test "what cannot be a tool is left out with its reason" do
    file = %{"requestBody" => %{"content" => %{"multipart/form-data" => %{"schema" => %{}}}}}
    xml = %{"requestBody" => %{"content" => %{"application/xml" => %{"schema" => %{}}}}}

    basic = %{
      "components" => %{
        "securitySchemes" => %{"login" => %{"type" => "http", "scheme" => "basic"}}
      }
    }

    other = %{"$ref" => "./common.yml#/Page"}

    endless = %{
      "components" => %{"parameters" => %{"A" => %{"$ref" => "#/components/parameters/A"}}}
    }

    assert left(one(%{"deprecated" => true})) == ["old"]

    assert left(one(%{"servers" => [%{"url" => "https://upload.shop.example/v2"}]})) == [
             "elsewhere"
           ]

    assert left(one(%{"servers" => [%{"url" => "https://api.shop.example/v3"}]})) == ["elsewhere"]
    assert left(one(%{"servers" => [%{"url" => @url <> "/"}]})) == []
    assert left(one(%{"parameters" => [parameter("s", "cookie")]})) == ["cookie"]
    assert left(one(%{"parameters" => [other]})) == ["reference"]
    assert left(one(%{"requestBody" => other})) == ["reference"]

    assert left(one(%{"parameters" => [%{"$ref" => "#/components/parameters/A"}]}, endless)) == [
             "reference"
           ]

    assert left(document(%{"/orders" => other})) == ["reference"]
    assert left(one(file)) == ["file"]
    assert left(one(xml)) == ["not_json"]
    assert left(one(%{"security" => [%{"login" => []}]}, basic)) == ["sign_in"]
    assert left(one(%{"security" => [%{"login" => []}, %{}]}, basic)) == []

    assert left(one(%{"parameters" => [parameter("a", "query"), parameter("a", "header")]})) == [
             "inputs"
           ]

    for path <- [
          "/a?b=1",
          "/a#b",
          "/a/{id}",
          "/a/../b",
          "/a/%2e%2E/b",
          "/a\\..\\b",
          "/a b",
          "/a\r\nb"
        ] do
      assert left(document(%{path => %{"get" => %{}}})) == ["address"], path
    end

    for reason <- Map.keys(Description.reasons()),
        do: refute(Description.reason(reason) == reason)
  end

  describe "an input too big to list" do
    test "that a call can do without is shortened, and the others stay whole" do
      tool = tool(filtered(3_000))
      assert %{"filter" => filter, "page" => page, "sort" => _sort} = inputs(tool)
      assert %{"type" => "object", "description" => "Only the orders that fit."} = filter
      assert Map.keys(filter) -- ["type", "description"] == [Servers.not_listed()]
      assert page == %{"type" => "string"}
      refute is_map_key(tool["inputSchema"], "$defs")
      assert {[^tool], []} = Definition.split([tool])

      whole = tool(filtered(30))
      assert whole["inputSchema"]["$defs"]["Filter"]["properties"]["f30"]
      refute inspect(whole) =~ Servers.not_listed()
    end

    test "is another one as soon as a part that is not shown is, and else the same" do
      mark = fn document -> inputs(tool(document))["filter"][Servers.not_listed()] end
      assert mark.(filtered(3_000)) == mark.(filtered(3_000))
      assert mark.(filtered(3_000)) != mark.(filtered(3_001))

      renamed = %{"f1" => %{"type" => "string", "description" => "Pays the order."}}
      assert mark.(filtered(3_000)) != mark.(filtered(3_000, renamed))
      # An example is no part of what a tool takes.
      with_example = put_in(filtered(3_000), ["components", "schemas", "Filter", "example"], %{})
      assert mark.(filtered(3_000)) == mark.(with_example)
    end

    test "that a call needs leaves the operation out" do
      document =
        update_in(filtered(3_000), ["paths", "/orders", "get", "parameters"], fn [filter | rest] ->
          [Map.put(filter, "required", true) | rest]
        end)

      assert {[], [{"get_orders", "too_big"}]} = tools(document)
    end

    test "is shortened to the kinds its choices have" do
      parts = %{
        "type" => "object",
        "properties" => Map.new(1..3_000, &{"p#{&1}", %{"type" => "string"}})
      }

      choices = %{"anyOf" => [parts, %{"type" => "array", "items" => parts}]}
      body = tool(one(json_body(choices)))
      assert inputs(body)["body"]["type"] == ["object", "array"]
    end
  end

  test "shapes real services write are read as they are meant" do
    # ash_json_api writes a query's style on what is in the path.
    by_id = %{"parameters" => [Map.put(parameter("id", "path"), "style", "form")]}
    assert {[tool], []} = tools(document(%{"/orders/{id}" => %{"get" => by_id}}))
    assert tool["_meta"]["mishka/request"]["in"] == %{"id" => "path"}

    # Stripe gives a DELETE a form of no fields.
    none = %{"type" => "object", "properties" => %{}, "additionalProperties" => false}
    form = %{"content" => %{"application/x-www-form-urlencoded" => %{"schema" => none}}}
    assert {[tool], []} = tools(document(%{"/orders" => %{"delete" => %{"requestBody" => form}}}))
    refute is_map_key(tool["_meta"]["mishka/request"], "body")

    matrix = %{"parameters" => [Map.put(parameter("id", "path"), "style", "matrix")]}
    assert left(document(%{"/orders/{id}" => %{"get" => matrix}})) == ["address"]
  end

  test "a schema with a reference to another file, or too big, is no tool and says which" do
    outside =
      json_body(%{"type" => "object", "properties" => %{"a" => %{"$ref" => "pet.yml#/Pet"}}})

    assert {[], [{"post_orders", "reference"}]} = tools(one(outside))

    wide = %{
      "type" => "object",
      "properties" => Map.new(1..30_000, &{"p#{&1}", %{"type" => "string"}})
    }

    assert {[], [{"post_orders", "too_big"}]} = tools(one(needed(json_body(wide))))

    deep =
      Enum.reduce(
        1..40,
        %{"type" => "string"},
        &%{"type" => "object", "properties" => %{"p#{&1}" => &2}}
      )

    assert {[], [{"post_orders", "too_big"}]} =
             tools(one(json_body(Map.put(deep, "required", ["p40"]))))
  end

  test "a shared operationId names neither operation; two of one hub name keep the first" do
    document =
      document(%{
        "/a" => %{"get" => %{"operationId" => "same"}},
        "/b" => %{"get" => %{"operationId" => "same"}},
        "/c-d" => %{"get" => %{}},
        "/c/d" => %{"get" => %{}}
      })

    {:ok, read} = read(document)

    assert [{"get_a", nil}, {"get_b", nil}, {"get_c_d", nil}, {"get_c_d", "same_name"}] =
             Enum.map(read.operations, &{&1.name, &1.left})
  end

  test "a text that is no OpenAPI 3 description is refused with a sentence" do
    assert {:error, "This is a Swagger 2.0 file." <> _rest} = read(%{"swagger" => "2.0"})
    assert {:error, "This is a Swagger 2.0 file." <> _rest} = read("swagger: 2.0")
    assert {:error, "This description lists no operations."} = read(document([]))

    assert {:error, "The hub reads OpenAPI 3" <> _rest} =
             read(document(%{}, %{"openapi" => "4.0.0"}))

    for text <- [
          "",
          "[1, 2]",
          "{",
          "<!doctype html><p>Sign in",
          "- a",
          "just words",
          <<0xFF, 0xFE>>
        ] do
      assert {:error, "There is no OpenAPI description at this address, in JSON or YAML."} =
               read(text)
    end
  end

  test "paths that share an item by reference are operations of their own" do
    item = %{
      "parameters" => [%{"name" => "id", "in" => "path", "required" => true}],
      "get" => %{"summary" => "Reads one"}
    }

    paths =
      Map.new(~w(/a/{id} /b/{id} /c/{key}), &{&1, %{"$ref" => "#/components/pathItems/One"}})

    document = document(paths, %{"components" => %{"pathItems" => %{"One" => item}}})
    {:ok, read} = read(document)

    assert [%{path: "/a/{id}", left: nil}, %{path: "/b/{id}", left: nil}, last] = read.operations
    assert %{path: "/c/{key}", left: "address", inputs: [], body: nil} = last
    assert {[%{"title" => "Reads one"}, _b], []} = Description.tools(read, :all)
  end

  test "schemas whose names are written alike keep a name each" do
    names = ["Item", "Item!", "Item?", "Item_2", "Item_2!"]

    fields = Map.new(names, &{"for " <> &1, %{"$ref" => "#/components/schemas/" <> &1}})
    schemas = Map.new(names, &{&1, %{"type" => "string", "title" => &1}})

    %{"inputSchema" => %{"$defs" => defs, "properties" => inputs}} =
      %{"type" => "object", "properties" => fields}
      |> json_body()
      |> one(%{"components" => %{"schemas" => schemas}})
      |> tool()

    assert map_size(defs) == 5

    for name <- names do
      assert "#/$defs/" <> kept = inputs["for " <> name]["$ref"]
      assert defs[kept]["title"] == name
    end
  end

  # Twice as much of both would be four times the work if each were read for each.
  test "a file twice as long is about twice the work, whatever it repeats" do
    shared = fn many ->
      item = %{
        "parameters" => for(n <- 1..many, do: %{"$ref" => "#/components/parameters/p#{n}"}),
        "get" => %{}
      }

      parameters = Map.new(1..many, &{"p#{&1}", %{"name" => "p#{&1}", "in" => "query"}})
      components = %{"pathItems" => %{"All" => item}, "parameters" => parameters}

      1..many
      |> Map.new(&{"/a#{&1}", %{"$ref" => "#/components/pathItems/All"}})
      |> document(%{"components" => components})
    end

    alike = fn many ->
      names = for n <- 1..many, do: String.duplicate("!", n)
      refs = for name <- names, do: %{"$ref" => "#/components/schemas/" <> name}

      %{"anyOf" => refs}
      |> json_body()
      |> one(%{"components" => %{"schemas" => Map.new(names, &{&1, %{}})}})
    end

    assert work(fn -> read(shared.(200)) end) < 3 * work(fn -> read(shared.(100)) end)
    assert work(fn -> tools(alike.(400)) end) < 3 * work(fn -> tools(alike.(200)) end)
  end

  defp work(fun) do
    {:reductions, before} = Process.info(self(), :reductions)
    fun.()
    {:reductions, now} = Process.info(self(), :reductions)
    now - before
  end

  test "parts of the wrong kind are passed over, never raised on" do
    odd = [nil, 1, "x", [], %{}, [nil], %{"a" => 1}, true]

    for value <- odd do
      operation = %{
        "operationId" => value,
        "summary" => value,
        "tags" => value,
        "parameters" => value,
        "requestBody" => value,
        "security" => value,
        "servers" => value,
        "deprecated" => value
      }

      more = %{"info" => value, "servers" => value, "security" => value, "components" => value}
      assert {:ok, read} = operation |> one() |> Map.merge(more) |> read()
      assert {_tools, _left} = Description.tools(read, :all)

      assert {:ok, read} = read(one(json_body(value)))
      assert {_tools, _left} = Description.tools(read, :all)
      assert {:ok, _read} = read(document(%{"/a" => value, "b" => value}))
    end
  end

  test "2001 operations list 2000 and say how many there are" do
    paths = Map.new(1..2001, &{"/p#{&1}", %{"get" => %{}}})
    {:ok, read} = read(document(paths))

    assert length(read.operations) == 2000
    assert read.facts.listed == 2001
  end

  test "a YAML text whose anchors stand for billions of values is refused" do
    anchors =
      for level <- 1..12, into: "a0: &a0 x\n" do
        aliases = String.duplicate("  - *a#{level - 1}\n", 10)
        "a#{level}: &a#{level}\n" <> aliases
      end

    assert {:error, _sentence} = read("openapi: 3.0.0\npaths: {}\n" <> anchors)

    assert {:error, "A description in YAML" <> _rest} =
             read("a: " <> String.duplicate("x", 2 * 1024 * 1024))
  end

  test "words of a description make no atom" do
    word = fn ->
      made = "w" <> Base.encode16(:crypto.strong_rand_bytes(8))
      send(self(), {:word, made})
      made
    end

    paths =
      Map.new(1..500, fn _each ->
        {"/" <> word.(),
         %{
           "get" => %{"operationId" => word.(), "parameters" => [parameter(word.(), "query")]},
           "post" =>
             json_body(%{
               "type" => word.(),
               "format" => word.(),
               "properties" => %{word.() => %{}}
             })
         }}
      end)

    {tools, []} = paths |> document() |> tools()

    assert length(tools) == 1000

    # Each word is asked for itself, as the node's count of atoms is of every test that runs beside.
    for _word <- 1..3000 do
      assert_received {:word, made}
      assert_raise ArgumentError, fn -> String.to_existing_atom(made) end
    end
  end

  test "a NUL leaves the texts, which the database does not keep" do
    operation =
      %{
        "type" => "object",
        "properties" => %{"a\0b" => %{"description" => "x\0y", "enum" => ["\0z"]}}
      }
      |> json_body()
      |> Map.merge(%{"summary" => "Adds\0 one", "operationId" => "add\0one"})

    tool = tool(one(operation))
    refute tool |> JSON.encode!() |> String.contains?("\\u0000")
    assert tool["title"] == "Adds one"
  end

  test "a server's address takes each variable's default once, as it is written" do
    servers = fn url, variables ->
      %{"servers" => [%{"url" => url, "variables" => variables}]}
    end

    named = fn more ->
      {:ok, read} = read(one(%{}, more))
      read.facts.names
    end

    assert named.(
             servers.("https://{region}.other.example/{version}", %{
               "region" => %{"default" => "eu"},
               "version" => %{"default" => "v3"}
             })
           ) == ["https://eu.other.example/v3"]

    chained =
      for {name, next} <- [{"a", "b"}, {"b", "c"}, {"c", "d"}],
          into: %{"d" => %{"default" => "x"}},
          do: {name, %{"default" => String.duplicate("{#{next}}", 10)}}

    # The default of `a` names `b`, which is no variable of the address itself.
    assert named.(servers.("https://other.example/{a}", chained)) == []

    long = %{"a" => %{"default" => String.duplicate("a", 201)}}
    assert named.(servers.("https://other.example/{a}", long)) == []
    assert named.(servers.("https://other.example/" <> String.duplicate("a", 2000), %{})) == []
  end

  test "a long text many operations share is cut before it is read" do
    long = String.duplicate("a", 200_000)

    operation = fn text ->
      %{"summary" => text, "description" => text, "tags" => [text], "responses" => %{}}
    end

    kept = fn text ->
      shared = %{
        "paths" => for(n <- 1..3, into: %{}, do: {"/o#{n}", %{"$ref" => "#/shared"}}),
        "shared" => %{"post" => operation.(text)}
      }

      {:ok, %{operations: [_one, _two, _three] = operations}} = read(document(%{}, shared))

      for %{title: title, said: said, tag: tag} <- operations,
          held <- [title, said, tag],
          do: held
    end

    # Cleaning copies a text, and a piece of the copy keeps all of it in memory.
    assert Enum.all?(kept.("\0" <> long), &(:binary.referenced_byte_size(&1) <= 16_000))

    # One letter with 100,000 marks on it is one letter still.
    marked = kept.("e" <> String.duplicate("\u0301", 100_000))
    assert Enum.all?(marked, &(String.valid?(&1) and byte_size(&1) <= 16_000))
  end

  test "a default server of the description is told when calls go elsewhere" do
    servers = [
      %{
        "url" => "https://{region}.shop.example/v2",
        "variables" => %{"region" => %{"default" => "eu"}}
      },
      %{"url" => @url},
      %{"url" => "/v9"}
    ]

    {:ok, read} = read(document(%{}, %{"servers" => servers}))
    assert read.facts.names == ["https://eu.shop.example/v2", "https://docs.shop.example/v9"]
  end
end
