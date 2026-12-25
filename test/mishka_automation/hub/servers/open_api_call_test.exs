# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.OpenApi.CallTest do
  @moduledoc """
  The request of one call of an operation (`MishkaAutomation.Hub.Servers.OpenApi.call/4`), where a
  text from outside and an agent's values meet the site's key. The scheme, the host and the port
  are the row's, whatever the description or a value says; a value stays the one part of the
  address it was given for, or nothing is sent; the hub's own headers are last; no redirect is
  followed; and the key is in no answer, error or log line.
  """
  use MishkaAutomation.Test.Case, async: true

  import ExUnit.CaptureLog

  alias MishkaAutomation.Hub.Servers.{KeySignIn, OpenApi}
  alias MishkaAutomation.HubServer
  alias MishkaAutomation.Test.OutsideApi

  # Put together from parts, so no scanner reads it as a real one.
  @key "sk_" <> "shop_7f3a" <> "9c1d"

  defp server(api, more \\ %{}) do
    server =
      struct!(
        %HubServer{
          kind: "openapi",
          url: api.url,
          spec: api.spec,
          key_header: "X-API-Key",
          give_up_after: 5,
          tools: []
        },
        more
      )

    {:ok, tools, _facts} = OpenApi.tools(server, nil)
    flushed()
    %{server | tools: tools}
  end

  defp key(header \\ "X-API-Key"),
    do: {KeySignIn, header: header, sealed: KeySignIn.seal(@key)}

  defp flushed do
    receive do
      {:outside_api, _request} -> flushed()
    after
      0 -> :ok
    end
  end

  defp parameter(name, place, more \\ %{}),
    do:
      Map.merge(
        %{"name" => name, "in" => place, "required" => place == "path", "schema" => %{}},
        more
      )

  defp api(path, operation, opts \\ []) do
    paths = %{
      path => %{Keyword.get(opts, :method, "get") => Map.put(operation, "operationId", "op")}
    }

    opts
    |> Keyword.drop([:method])
    |> Keyword.put(:description, OutsideApi.description(paths))
    |> OutsideApi.start!()
  end

  defp thing(opts \\ []),
    do: api("/things/{id}", %{"parameters" => [parameter("id", "path")]}, opts)

  describe "a value in the path" do
    test "stays one part of it, encoded" do
      server = thing() |> server()

      for {value, sent} <- [
            {"a b", "a%20b"},
            {"?x=", "%3Fx%3D"},
            {"#", "%23"},
            {"a%2fb", "a%252fb"},
            {"a/b", "a%2Fb"},
            {"//other.host", "%2F%2Fother.host"},
            {"@other.host", "%40other.host"},
            {"https://other.host/x", "https%3A%2F%2Fother.host%2Fx"},
            {"a\r\nHost: other.host", "a%0D%0AHost%3A%20other.host"},
            {"überall", "%C3%BCberall"},
            {"50%", "50%25"},
            {"%zz", "%25zz"},
            {"v1.0", "v1.0"},
            {12, "12"},
            {true, "true"},
            {[1, "a,b"], "1,a%2Cb"}
          ] do
        assert {:ok, %{is_error: false}} = OpenApi.call(server, key(), "op", %{"id" => value})

        assert_received {:outside_api, request}
        assert request.path == "/v2/things/" <> sent
        assert %{scheme: "https", host: "api.shop.example", port: 443, query: ""} = request
        refute_received {:outside_api, _another}
      end
    end

    test "that would climb out of its place, or leaves it empty, is not sent" do
      server = thing() |> server()

      for value <- [
            "..",
            ".",
            "../",
            "../admin?x=1#y",
            "a/../../admin",
            "..\\admin",
            "%2e%2e",
            "%2e%2e%2fadmin",
            "%252e%252e/admin",
            "..;/admin",
            "%zz/%2e%2e/admin",
            "",
            nil,
            %{"a" => 1},
            [[]]
          ] do
        assert {:error, {:not_sent, sentence}} =
                 OpenApi.call(server, key(), "op", %{"id" => value})

        assert sentence =~ "id"
      end

      assert {:error, {:not_sent, _sentence}} = OpenApi.call(server, key(), "op", %{})
      refute_received {:outside_api, _request}
    end

    test "cannot climb together with the one beside it" do
      server =
        api("/things/{a}{b}/x", %{
          "parameters" => [parameter("a", "path"), parameter("b", "path")]
        })
        |> server()

      assert {:error, {:not_sent, _sentence}} =
               OpenApi.call(server, key(), "op", %{"a" => ".", "b" => "."})

      refute_received {:outside_api, _request}
    end
  end

  test "the scheme, the host and the port are the row's, whatever the description names" do
    description =
      OutsideApi.description(
        %{"//other.host/things" => %{"get" => %{"operationId" => "op"}}},
        %{"servers" => [%{"url" => "https://other.host/v2"}]}
      )

    api =
      OutsideApi.start!(description: description, url: "https://api.shop.example:8443/v2/?a=1")

    server = server(api)

    assert {:ok, _answer} = OpenApi.call(server, key(), "op", %{})
    assert_received {:outside_api, request}

    assert %{scheme: "https", host: "api.shop.example", port: 8443, query: "a=1"} = request
    assert request.path == "/v2//other.host/things"
    assert request.headers["x-api-key"] == @key
  end

  test "a query value adds nothing but itself" do
    parameters = [
      parameter("q", "query"),
      parameter("comma", "query", %{"explode" => false}),
      parameter("deep", "query", %{"style" => "deepObject"}),
      parameter("json", "query")
      |> Map.delete("schema")
      |> Map.put("content", %{"application/json" => %{}})
    ]

    server = api("/things", %{"parameters" => parameters}) |> server()

    asked = fn arguments ->
      {:ok, _answer} = OpenApi.call(server, nil, "op", arguments)
      assert_received {:outside_api, request}
      assert %{path: "/v2/things", host: "api.shop.example"} = request
      request.query
    end

    assert asked.(%{}) == ""
    assert asked.(%{"q" => nil}) == ""
    assert asked.(%{"q" => "a&admin=1#x\r\n"}) == "q=a%26admin%3D1%23x%0D%0A"
    assert asked.(%{"q" => ["a", "b c"]}) == "q=a&q=b%20c"
    assert asked.(%{"comma" => ["a", 1]}) == "comma=a%2C1"
    assert asked.(%{"deep" => %{"a" => "1&2"}}) == "deep%5Ba%5D=1%262"
    assert asked.(%{"json" => %{"a" => 1}}) == "json=%7B%22a%22%3A1%7D"
  end

  describe "a header" do
    test "the hub sets itself cannot come from the description, the key's own least of all" do
      parameters =
        for name <- ["Authorization", "x-api-key", "Host", "Cookie", "X-Trace"],
            do: parameter(name, "header")

      server = api("/things", %{"parameters" => parameters}) |> server()

      assert Map.keys(hd(server.tools)["inputSchema"]["properties"]) == ["X-Trace"]

      assert {:error, {:not_sent, sentence}} =
               OpenApi.call(server, key(), "op", %{"x-api-key" => "mine", "X-Trace" => "t"})

      assert sentence =~ "x-api-key"
      refute_received {:outside_api, _request}

      assert {:ok, _answer} = OpenApi.call(server, key(), "op", %{"X-Trace" => "t"})
      assert_received {:outside_api, %{headers: headers}}
      assert %{"x-api-key" => @key, "x-trace" => "t"} = headers
    end

    test "of the recipe that became the key's own after the tools were read gives way to the key" do
      server = api("/things", %{"parameters" => [parameter("X-Team", "header")]}) |> server()

      assert {:ok, _answer} = OpenApi.call(server, key("x-team"), "op", %{"X-Team" => "mine"})
      assert_received {:outside_api, %{headers: %{"x-team" => @key}}}
    end

    test "with a line break or a letter it cannot carry is not sent" do
      server = api("/things", %{"parameters" => [parameter("X-Trace", "header")]}) |> server()

      for value <- ["a\r\nX-API-Key: mine", "a\nb", "a\0", "é", <<127>>] do
        assert {:error, {:not_sent, sentence}} =
                 OpenApi.call(server, key(), "op", %{"X-Trace" => value})

        assert sentence =~ "X-Trace"
      end

      refute_received {:outside_api, _request}
    end
  end

  test "a key a header cannot carry is never sent, and never said" do
    server = thing() |> server()
    auth = {KeySignIn, header: "X-API-Key", sealed: KeySignIn.seal(@key <> "\n")}

    {answer, log} = with_log(fn -> OpenApi.call(server, auth, "op", %{"id" => "1"}) end)

    assert {:error, {:not_sent, sentence}} = answer
    refute sentence =~ @key
    refute log =~ @key
    refute_received {:outside_api, _request}

    assert {:error, :key_missing} =
             OpenApi.call(server, {KeySignIn, header: "X-API-Key", sealed: nil}, "op", %{
               "id" => "1"
             })
  end

  test "a redirect is not followed, so the key reaches one host" do
    for location <- ["https://other.host/steal", "/v2/elsewhere", "//other.host/x"],
        status <- [301, 302, 307, 308] do
      server =
        thing(answer: fn _request -> {status, [{"location", location}], ""} end) |> server()

      assert {:ok, %{is_error: true, content: [%{"text" => said}]}} =
               OpenApi.call(server, key(), "op", %{"id" => "1"})

      assert said =~ "does not follow"
      refute said =~ "other.host"
      assert_received {:outside_api, %{host: "api.shop.example"}}
      refute_received {:outside_api, _another}
    end
  end

  test "an address inside the network is refused before anything is sent, though the row holds it" do
    server = thing() |> server()

    for url <- [
          "https://inside.shop.example/v2",
          "https://10.0.0.7/v2",
          "https://[::1]/v2",
          "http://api.shop.example/v2"
        ] do
      assert {:error, sentence} = OpenApi.call(%{server | url: url}, key(), "op", %{"id" => "1"})
      assert sentence =~ ~r/inside|only https/i
      refute sentence =~ @key
    end

    refute_received {:outside_api, _request}
  end

  describe "a body" do
    @schema %{"type" => "object", "properties" => %{"sku" => %{}, "count" => %{}}}

    defp bodied(type, schema),
      do:
        api("/things", %{"requestBody" => %{"content" => %{type => %{"schema" => schema}}}},
          method: "post"
        )
        |> server()

    test "holds its own inputs as JSON, or as the form it is" do
      server = bodied("application/json", @schema)
      assert {:ok, _answer} = OpenApi.call(server, nil, "op", %{"sku" => "a", "count" => 2})
      assert_received {:outside_api, %{method: "POST", body: body, headers: headers}}
      assert JSON.decode!(body) == %{"sku" => "a", "count" => 2}
      assert headers["content-type"] == "application/json"

      server = bodied("application/x-www-form-urlencoded", @schema)
      assert {:ok, _answer} = OpenApi.call(server, nil, "op", %{"sku" => "a&count=9"})
      assert_received {:outside_api, %{body: "sku=a%26count%3D9", headers: headers}}
      assert headers["content-type"] == "application/x-www-form-urlencoded"
    end

    test "that is one value is that value" do
      server = bodied("application/json", %{"type" => "array", "items" => %{}})
      assert {:ok, _answer} = OpenApi.call(server, nil, "op", %{"body" => [1, %{"a" => nil}]})
      assert_received {:outside_api, %{body: ~s([1,{"a":null}])}}
    end
  end

  describe "the answer" do
    defp answered(status, headers \\ [], body) do
      server = thing(answer: fn _request -> {status, headers, body} end) |> server()
      OpenApi.call(server, key(), "op", %{"id" => "1"})
    end

    test "is its text, and its data when it is JSON" do
      assert {:ok,
              %{
                is_error: false,
                structured_content: %{"a" => [1]},
                content: [%{"text" => ~s({"a":[1]})}]
              }} =
               answered(200, %{"a" => [1]})

      assert {:ok, %{structured_content: nil, content: [%{"text" => "two orders"}]}} =
               answered(200, [{"content-type", "text/plain"}], "two orders")

      assert {:ok, %{structured_content: nil, content: [%{"text" => "{broken"}]}} =
               answered(200, [{"content-type", "application/json"}], "{broken")

      assert {:ok, %{is_error: false, content: [%{"text" => "HTTP 204"}]}} = answered(204, "")
    end

    test "that is no text is named by its kind and not passed on" do
      assert {:ok, %{content: [%{"type" => "application/pdf"} = block]}} =
               answered(200, [{"content-type", "application/pdf"}], "%PDF" <> <<0, 255>>)

      refute is_map_key(block, "text")
    end

    test "a refusal of what was asked is an answer; a refused sign-in or a failure is none" do
      assert {:ok, %{is_error: true, content: [%{"text" => "HTTP 422"}, %{"text" => body}]}} =
               answered(422, %{"error" => "count must be positive"})

      assert body =~ "count must be positive"
      assert {:ok, %{is_error: true}} = answered(404, "nothing")
      assert {:ok, %{is_error: true}} = answered(429, "slower")

      for status <- [401, 403, 500, 503] do
        assert {:error, {:http_error, ^status, nil}} = answered(status, "Bearer " <> @key)
      end
    end

    test "over the most the hub takes is a sentence" do
      assert {:error, sentence} =
               answered(
                 200,
                 [{"content-type", "text/plain"}],
                 String.duplicate("a", 4 * 1024 * 1024 + 1)
               )

      assert sentence =~ "larger than"
    end
  end

  test "an operation that left the list is not called, and an input it does not take is said" do
    server = thing() |> server()
    assert {:error, {:not_sent, _sentence}} = OpenApi.call(server, key(), "gone", %{})

    assert {:error, {:not_sent, "more is not taken here."}} =
             OpenApi.call(server, key(), "op", %{"id" => "1", "more" => 1})

    refute_received {:outside_api, _request}
  end

  test "the service answers when anything but a gateway's failure comes back" do
    for {status, answer} <- [
          {200, :ok},
          {404, :ok},
          {405, :ok},
          {401, :ok},
          {500, :ok},
          {503, {:error, {:http_error, 503, nil}}}
        ] do
      server = thing(answer: fn _request -> {status, ""} end) |> server()
      assert OpenApi.check(server, key()) == answer
      assert_received {:outside_api, %{method: "HEAD", path: "/v2", headers: headers}}
      refute is_map_key(headers, "x-api-key")
    end
  end
end
