# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.OutsideApi do
  @moduledoc """
  A service with an OpenAPI description, for a test: what a server of the kind `openapi`
  (`MishkaAutomation.Hub.Servers.OpenApi`) reads and calls. It stands behind
  `MishkaAutomation.StepType.Net`'s `Req.Test` stub, so no request leaves the machine, while the
  address check, the redirects and the sign-in of the real path all run.

      api = OutsideApi.start!()

      MishkaAutomation.HubServer
      |> Ash.Changeset.for_create(:add, OutsideApi.attrs(api), actor: admin, tenant: site.id)
      |> Ash.create!()

      assert_receive {:outside_api, %{method: "GET", host: "docs.shop.example"}}

  Unless given another, the description is a small shop: `listOrders` and `readOrder` (GET),
  `createOrder` (POST with a JSON body) and `removeOrder` (DELETE), at
  `https://api.shop.example/v2`, with its description at `https://docs.shop.example/openapi.json`.
  The suite's resolver answers a public address for every name but one that starts with `inside.`.

  Every request it gets is told to the test that started it, `{:outside_api, request}`, with its
  `method`, `scheme`, `host`, `port`, `path` (as it was sent, still encoded), `query`, `headers`
  (a map, names in lower case) and `body`, so a test asserts what was sent, and what was not.

  A page or a job in another process reaches it when the test shares its stubs
  (`setup :set_req_test_to_shared`, from `Req.Test`).

  ## Options of `start!/1`

    * `description`: a map, or the text itself;
    * `answer`: `fn request -> {status, body} | {status, headers, body} end` for every request but
      the one for the description; a map or a list as the body is sent as JSON. Default: 200 with
      `%{"ok" => true}`;
    * `described`: the same function for the request of the description, to stand for one that
      moved, fails or needs a sign-in;
    * `url` and `spec`: the two addresses.
  """

  alias MishkaAutomation.StepType.Net

  @url "https://api.shop.example/v2"
  @spec_url "https://docs.shop.example/openapi.json"

  @typedoc "A running stand-in."
  @type t :: %{url: String.t(), spec: String.t(), state: pid()}

  @doc "Starts a stand-in for the calling test, see the moduledoc."
  @spec start!(keyword()) :: t()
  def start!(opts \\ []) do
    owner = self()
    url = Keyword.get(opts, :url, @url)
    spec = Keyword.get(opts, :spec, @spec_url)

    kept = %{
      description: Keyword.get_lazy(opts, :description, &description/0),
      answer: Keyword.get(opts, :answer, fn _request -> {200, %{"ok" => true}} end),
      described: Keyword.get(opts, :described)
    }

    state =
      ExUnit.Callbacks.start_supervised!(%{
        id: {__MODULE__, make_ref()},
        start: {Agent, :start_link, [fn -> kept end]}
      })

    Req.Test.stub(Net, fn conn ->
      {conn, request} = seen(conn)
      send(owner, {:outside_api, request})

      state
      |> Agent.get(& &1)
      |> reply(request, URI.parse(spec))
      |> sent(conn)
    end)

    %{url: url, spec: spec, state: state}
  end

  @doc "Changes `:description`, `:answer` or `:described` of a running stand-in."
  @spec set!(t(), atom(), term()) :: :ok
  def set!(%{state: state}, key, value) when key in [:description, :answer, :described],
    do: Agent.update(state, &Map.put(&1, key, value))

  @doc "What \"Add a server\" is given for this service, with `more` over it."
  @spec attrs(t(), map()) :: map()
  def attrs(%{url: url, spec: spec}, more \\ %{}),
    do:
      Map.merge(
        %{name: "Shop", kind: "openapi", url: url, spec: spec, auth: "none", prefix: "shop"},
        more
      )

  @doc "The shop's description, with `paths` in place of its own and `more` over the whole."
  @spec description(map() | nil, map()) :: map()
  def description(paths \\ nil, more \\ %{}),
    do:
      Map.merge(
        %{
          "openapi" => "3.1.0",
          "info" => %{"title" => "Shop API", "version" => "1.4.0"},
          "servers" => [%{"url" => @url}],
          "paths" => paths || shop()
        },
        more
      )

  @doc "`count` operations that only read, `/things/1` and on, for a description that is long."
  @spec many(pos_integer()) :: map()
  def many(count),
    do:
      Map.new(1..count, fn number ->
        {"/things/#{number}",
         %{
           "get" => %{
             "operationId" => "thing#{number}",
             "summary" => "Reads thing #{number}",
             "tags" => ["Shelf #{rem(number, 3)}"]
           }
         }}
      end)

  defp shop,
    do: %{
      "/orders" => %{
        "get" => %{
          "operationId" => "listOrders",
          "summary" => "Lists the orders",
          "tags" => ["Orders"],
          "parameters" => [
            input("status", "query", "string"),
            input("X-Trace", "header", "string")
          ]
        },
        "post" => %{
          "operationId" => "createOrder",
          "summary" => "Creates an order",
          "tags" => ["Orders"],
          "requestBody" => %{
            "required" => true,
            "content" => %{
              "application/json" => %{
                "schema" => %{
                  "type" => "object",
                  "required" => ["sku"],
                  "properties" => %{
                    "sku" => %{"type" => "string"},
                    "count" => %{"type" => "integer"}
                  }
                }
              }
            }
          }
        }
      },
      "/orders/{id}" => %{
        "parameters" => [input("id", "path", "string")],
        "get" => %{"operationId" => "readOrder", "summary" => "Reads one order"},
        "delete" => %{"operationId" => "removeOrder", "summary" => "Removes an order"}
      }
    }

  defp input(name, place, type),
    do: %{
      "name" => name,
      "in" => place,
      "required" => place == "path",
      "schema" => %{"type" => type}
    }

  defp seen(conn) do
    {:ok, body, conn} = Plug.Conn.read_body(conn, length: 20_000_000)

    {conn,
     %{
       method: conn.method,
       scheme: to_string(conn.scheme),
       host: conn.host,
       port: conn.port,
       path: conn.request_path,
       query: conn.query_string,
       headers: Map.new(conn.req_headers),
       body: body
     }}
  end

  defp reply(kept, %{host: host, path: path, method: "GET"} = request, %URI{
         host: host,
         path: path
       }) do
    case kept.described do
      nil -> {200, kept.description}
      described -> described.(request)
    end
  end

  defp reply(kept, request, _spec), do: kept.answer.(request)

  defp sent({status, body}, conn), do: sent({status, [], body}, conn)

  defp sent({status, headers, body}, conn) when is_map(body) or is_list(body),
    do: sent({status, [{"content-type", "application/json"} | headers], JSON.encode!(body)}, conn)

  # The body is what the test wrote, answered to the hub's own client inside this VM.
  # sobelow_skip ["XSS.SendResp"]
  defp sent({status, headers, body}, conn) do
    headers
    |> Enum.reduce(conn, fn {name, value}, conn ->
      Plug.Conn.put_resp_header(conn, name, value)
    end)
    |> Plug.Conn.send_resp(status, body)
  end
end
