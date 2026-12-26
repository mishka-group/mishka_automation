# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.DiscordWireTest do
  @moduledoc """
  The real wire of the kept connection (#51), `MishkaAutomation.Channels.Discord.Gateway.Wire.Mint`,
  against a socket of this node that speaks the bytes of RFC 6455. The TLS of the real Discord is not
  proven here.
  """

  use ExUnit.Case, async: true

  import Bitwise

  alias MishkaAutomation.Channels.Discord.Gateway.Wire.Mint, as: Wire

  @text 1
  @more 0
  @closed 8
  @ping 9
  @pong 10

  # A server that takes one connection, does the handshake and hands its socket to the test.
  setup do
    {:ok, listening} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listening)
    test = self()

    start_supervised!(
      {Task,
       fn ->
         {:ok, socket} = :gen_tcp.accept(listening)
         :ok = :gen_tcp.send(socket, shaken(socket, ""))
         :ok = :gen_tcp.controlling_process(socket, test)
         send(test, {:server, socket})
       end}
    )

    {:ok, wire} = Wire.open("ws://127.0.0.1:#{port}/?v=10&encoding=json")
    assert_receive {:server, socket}
    %{wire: upgraded(wire), server: socket}
  end

  defp shaken(socket, so_far) do
    {:ok, part} = :gen_tcp.recv(socket, 0)
    asked = so_far <> part

    case String.ends_with?(asked, "\r\n\r\n") do
      false -> shaken(socket, asked)
      true -> switched(asked)
    end
  end

  defp switched(asked) do
    assert asked =~ "GET /?v=10&encoding=json HTTP/1.1"
    [_line, key] = Regex.run(~r/sec-websocket-key: (\S+)/i, asked)
    proof = :crypto.hash(:sha, key <> "258EAFA5-E914-47DA-95CA-C5AB0DC85B11")

    "HTTP/1.1 101 Switching Protocols\r\nupgrade: websocket\r\nconnection: upgrade\r\n" <>
      "sec-websocket-accept: #{Base.encode64(proof)}\r\n\r\n"
  end

  defp upgraded(%{socket: nil} = wire) do
    assert_receive message when elem(message, 0) == :tcp
    {:ok, wire, []} = Wire.heard(wire, message)
    upgraded(wire)
  end

  defp upgraded(wire), do: wire

  # A frame of a server: what it is, its bytes, and whether it is the last of its text.
  defp frame(kind, data, last \\ 1) do
    size =
      case byte_size(data) do
        size when size < 126 -> <<size::8>>
        size when size < 65_536 -> <<126::8, size::16>>
        size -> <<127::8, size::64>>
      end

    <<last::1, 0::3, kind::4>> <> size <> data
  end

  defp heard(wire) do
    assert_receive message when elem(message, 0) in [:tcp, :tcp_closed]

    case Wire.heard(wire, message) do
      {:ok, wire, []} -> heard(wire)
      other -> other
    end
  end

  # What the site sent, its mask taken off.
  defp sent(socket) do
    {:ok, <<_last::4, kind::4, 1::1, size::7>>} = :gen_tcp.recv(socket, 2)
    {:ok, <<mask::binary-4>>} = :gen_tcp.recv(socket, 4)
    {:ok, data} = :gen_tcp.recv(socket, size)

    plain =
      for {byte, place} <- data |> :binary.bin_to_list() |> Enum.with_index(),
          into: "",
          do: <<bxor(byte, :binary.at(mask, rem(place, 4)))>>

    {kind, plain}
  end

  test "a text goes both ways", %{wire: wire, server: server} do
    {:ok, wire} = Wire.write(wire, ~s({"op":1}))
    assert sent(server) == {@text, ~s({"op":1})}

    :ok = :gen_tcp.send(server, frame(@text, "one") <> frame(@text, "two"))
    assert {:ok, _wire, [{:text, "one"}, {:text, "two"}]} = heard(wire)
  end

  test "a text that came in parts is one, and a ping between them is answered", ctx do
    parts = [frame(@text, ~s({"op":), 0), frame(@ping, "still there"), frame(@more, "11}")]
    for part <- parts, do: :ok = :gen_tcp.send(ctx.server, part)
    assert {:ok, _wire, [{:text, ~s({"op":11})}]} = heard(ctx.wire)
    assert sent(ctx.server) == {@pong, "still there"}
  end

  test "a text over the limit ends the wire before it is whole", %{wire: wire, server: server} do
    part = String.duplicate("x", 400_000)

    start_supervised!(
      {Task,
       fn ->
         :gen_tcp.send(server, frame(@text, part, 0))
         for _part <- 1..2, do: :gen_tcp.send(server, frame(@more, part, 0))
       end}
    )

    assert {:error, :too_big} = heard(wire)
  end

  test "a goodbye says its number, and a line that breaks is an error", ctx do
    goodbye = frame(@closed, <<4_004::16, "Authentication failed.">>)
    :ok = :gen_tcp.send(ctx.server, goodbye)
    assert {:ok, wire, [{:closed, 4_004}]} = heard(ctx.wire)
    :ok = :gen_tcp.close(ctx.server)
    assert {:error, _reason} = heard(wire)
  end

  test "the site says goodbye with a number too", %{wire: wire, server: server} do
    :ok = Wire.close(wire, 4_000)
    assert sent(server) == {@closed, <<4_000::16>>}
    assert {:error, :closed} = :gen_tcp.recv(server, 0)
  end

  test "a message of somebody else is not of this wire", %{wire: wire} do
    assert Wire.heard(wire, :another) == :unknown
  end

  test "nobody there is an error" do
    {:ok, listening} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(listening)
    :ok = :gen_tcp.close(listening)
    assert {:error, _reason} = Wire.open("ws://127.0.0.1:#{port}/")
  end

  test "only an address of Discord's own is trusted" do
    for url <- ["wss://gateway.discord.gg", "wss://gateway-us-east1-b.discord.gg"],
        do: assert(Wire.trusted?(url))

    for url <- [
          nil,
          "ws://gateway.discord.gg",
          "https://gateway.discord.gg",
          "wss://discord.gg.example.com",
          "wss://notdiscord.gg",
          "wss://me@gateway.discord.gg",
          "wss://gateway.discord.gg:8443",
          "practice://discord.gateway/1"
        ],
        do: refute(Wire.trusted?(url))
  end
end
