# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord.Gateway.Wire.Mint do
  @moduledoc """
  A WebSocket over TLS (`mint_web_socket`), for `MishkaAutomation.Channels.Discord.Gateway`. It has no process
  of its own.

  The socket is read one packet at a time, so what comes too fast waits in the network and not in the memory
  of this node. A text that came in parts is put together, and one that grows over 1 MiB ends the wire before
  it is whole.
  """

  @behaviour MishkaAutomation.Channels.Discord.Gateway.Wire

  @most 1_048_576
  @connect_ms 10_000

  defstruct [:conn, :ref, :socket, :status, headers: [], held: 0]

  @impl true
  def trusted?(url) when is_binary(url) do
    case URI.new(url) do
      {:ok, %URI{scheme: "wss", userinfo: nil, port: 443, host: host}} when is_binary(host) ->
        String.ends_with?(host, ".discord.gg")

      _another ->
        false
    end
  end

  def trusted?(_none), do: false

  @impl true
  def open(url) do
    %URI{scheme: scheme, host: host, port: port} = uri = URI.parse(url)
    {http, ws} = if scheme == "wss", do: {:https, :wss}, else: {:http, :ws}
    path = "#{uri.path || "/"}?#{uri.query}"
    options = [protocols: [:http1], transport_opts: [timeout: @connect_ms]]

    with {:ok, conn} <- Mint.HTTP.connect(http, host, port, options),
         {:ok, conn, ref} <- upgraded(conn, ws, path) do
      {:ok, %__MODULE__{conn: conn, ref: ref}}
    end
  end

  defp upgraded(conn, ws, path) do
    case Mint.WebSocket.upgrade(ws, conn, path, []) do
      {:ok, conn, ref} -> {:ok, conn, ref}
      {:error, conn, reason} -> broken(conn, reason)
    end
  end

  defp broken(conn, reason) do
    {:ok, _closed} = Mint.HTTP.close(conn)
    {:error, reason}
  end

  @impl true
  def write(wire, text), do: written(wire, {:text, text})

  defp written(%{socket: nil}, _frame), do: {:error, :not_open}

  defp written(wire, frame) do
    with {:ok, socket, data} <- Mint.WebSocket.encode(wire.socket, frame),
         {:ok, conn} <- Mint.WebSocket.stream_request_body(wire.conn, wire.ref, data) do
      {:ok, %{wire | socket: socket, conn: conn}}
    else
      {:error, _kept, reason} -> {:error, reason}
    end
  end

  @impl true
  def heard(wire, message) do
    case Mint.WebSocket.stream(wire.conn, message) do
      {:ok, conn, parts} -> read(parts, %{wire | conn: conn}, [])
      {:error, _conn, reason, _parts} -> {:error, reason}
      :unknown -> :unknown
    end
  end

  defp read([], wire, frames), do: {:ok, wire, Enum.reverse(frames)}

  defp read([{:status, _ref, status} | parts], wire, frames),
    do: read(parts, %{wire | status: status}, frames)

  defp read([{:headers, _ref, headers} | parts], %{socket: nil} = wire, frames),
    do: read(parts, %{wire | headers: headers}, frames)

  defp read([{:done, _ref} | parts], %{socket: nil} = wire, frames) do
    case Mint.WebSocket.new(wire.conn, wire.ref, wire.status, wire.headers) do
      {:ok, conn, socket} -> read(parts, %{wire | conn: conn, socket: socket}, frames)
      {:error, _conn, reason} -> {:error, reason}
    end
  end

  # The body of a refusal: no WebSocket was opened.
  defp read([{:data, _ref, _data} | parts], %{socket: nil} = wire, frames),
    do: read(parts, wire, frames)

  defp read([{:data, _ref, data} | parts], wire, frames) do
    case wire.held + byte_size(data) do
      held when held > @most -> {:error, :too_big}
      held -> decoded(%{wire | held: held}, data, parts, frames)
    end
  end

  defp read([{:error, _ref, reason} | _parts], _wire, _frames), do: {:error, reason}
  defp read([_another | parts], wire, frames), do: read(parts, wire, frames)

  defp decoded(wire, data, parts, frames) do
    with {:ok, socket, came} <- Mint.WebSocket.decode(wire.socket, data),
         {:ok, wire, frames} <-
           Enum.reduce_while(came, {:ok, %{wire | socket: socket}, frames}, &took/2) do
      read(parts, wire, frames)
    else
      {:error, _socket, reason} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  defp took({:text, text}, {:ok, wire, frames}),
    do: {:cont, {:ok, %{wire | held: 0}, [{:text, text} | frames]}}

  defp took({:close, code, _why}, {:ok, wire, frames}),
    do: {:halt, {:ok, wire, [{:closed, code} | frames]}}

  defp took({:ping, data}, {:ok, wire, frames}) do
    case written(wire, {:pong, data}) do
      {:ok, wire} -> {:cont, {:ok, wire, frames}}
      {:error, reason} -> {:halt, {:error, reason}}
    end
  end

  defp took({:error, reason}, _so_far), do: {:halt, {:error, reason}}
  defp took(_another, so_far), do: {:cont, so_far}

  @impl true
  def close(wire, code) do
    _told = written(wire, {:close, code, ""})
    {:ok, _closed} = Mint.HTTP.close(wire.conn)
    :ok
  end
end
