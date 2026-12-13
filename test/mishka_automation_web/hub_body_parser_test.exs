# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubBodyParserTest do
  @moduledoc """
  The hub's own body parser (`MishkaAutomationWeb.Hub.BodyParser`) in front of `:json`: a body to
  `/mcp/<group>` is read up to the hub's limit and decoded without raising, so a body that is not
  JSON or one too big is kept on the request for the door to answer; every other request goes to
  Plug's own parser as before.
  """
  use ExUnit.Case, async: true

  import Plug.Test

  alias MishkaAutomation.Hub.Message
  alias MishkaAutomationWeb.Hub.BodyParser

  @parsers Plug.Parsers.init(
             parsers: [BodyParser, :json],
             pass: ["*/*"],
             json_decoder: JSON,
             length: 8_000_000
           )

  defp parsed(path, body, type \\ "application/json") do
    :post
    |> conn(path, body)
    |> Plug.Conn.put_req_header("content-type", type)
    |> Plug.Parsers.call(@parsers)
  end

  test "an object, a list and a scalar are read as Plug's JSON parser reads them" do
    assert %{body_params: %{"jsonrpc" => "2.0"}} =
             conn = parsed("/mcp/all", ~s({"jsonrpc":"2.0"}))

    assert BodyParser.read(conn) == :ok

    assert %{body_params: %{"_json" => [1, 2]}} = parsed("/mcp/all", "[1,2]")
    assert %{body_params: %{"_json" => 5}} = parsed("/mcp/all", "5")
  end

  test "a body that is not JSON, an empty one included, is kept as unreadable" do
    for body <- [~s({"a":), "", "nope"] do
      conn = parsed("/mcp/all", body)
      assert conn.body_params == %{}
      assert BodyParser.read(conn) == :unreadable
    end
  end

  test "a body over the hub's limit is read no further and kept as too big" do
    body = JSON.encode!(%{"x" => String.duplicate("a", Message.biggest())})
    conn = parsed("/mcp/all", body)

    assert conn.body_params == %{}
    assert BodyParser.read(conn) == :too_big
  end

  test "another path, or a body that is not application/json, goes to the next parser" do
    assert_raise Plug.Parsers.ParseError, fn -> parsed("/webhooks/x/y", "nope") end
    assert BodyParser.read(parsed("/mcp/all/extra", ~s({"a":1}))) == :ok
    assert %{body_params: %{}} = conn = parsed("/mcp/all", "nope", "text/plain")
    assert BodyParser.read(conn) == :ok
  end
end
