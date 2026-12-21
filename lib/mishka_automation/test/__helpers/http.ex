# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Helpers.Http do
  @moduledoc """
  The plain HTTP/1.1 server under the test kit's stand-ins (`MishkaAutomation.Test.OutsideServer`
  for an MCP server, `MishkaAutomation.Test.AIStandIn` for a model provider): it listens on a free
  port of `127.0.0.1` for the calling test and hands each request to a function, so a client
  under test goes over real TCP (Finch, Req, a stream) with no mock of its transport.

      port = Http.listen!(fn %{method: "POST", path: "/v1/messages", body: body} ->
        {200, [{"content-type", "application/json"}], ~s({"ok":true})}
      end)

  A request is `%{method:, path:, headers:, body:, port:}`, its header names lower case. The
  function answers one of:

    * `{status, headers, body}`: one answer with its length;
    * `{:chunked, status, headers, chunks}`: an answer sent piece by piece
      (`transfer-encoding: chunked`), each chunk written as it comes, as a stream is;
    * `{:broken, status, headers, chunks}`: the same, but the connection closes after the last of
      `chunks` instead of ending the answer;
    * `:closed`: the connection closes with no answer;
    * `:hang`: no answer at all, until the client gives up.

  Each connection is read until its client closes it, so a client that keeps its connection
  (Finch's pool) sends many requests on it. The listener stops when the test ends
  (`ExUnit.Callbacks.start_supervised!/1`).
  """

  @typedoc "What the function answers for one request."
  @type reply ::
          {pos_integer(), [{String.t(), String.t()}], iodata()}
          | {:chunked, pos_integer(), [{String.t(), String.t()}], [iodata()]}
          | {:broken, pos_integer(), [{String.t(), String.t()}], [iodata()]}
          | :closed
          | :hang

  @doc "Starts a listener for the calling test, see the moduledoc; answers its port."
  @spec listen!((map() -> reply())) :: :inet.port_number()
  def listen!(answer) when is_function(answer, 1) do
    {:ok, listen} =
      :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])

    {:ok, port} = :inet.port(listen)

    acceptor =
      ExUnit.Callbacks.start_supervised!(%{
        id: {__MODULE__, port},
        start: {Task, :start_link, [fn -> accept(listen, answer, port) end]}
      })

    :ok = :gen_tcp.controlling_process(listen, acceptor)
    send(acceptor, :listening)
    port
  end

  defp accept(listen, answer, port) do
    receive do
      :listening -> loop(listen, answer, port)
    end
  end

  defp loop(listen, answer, port) do
    {:ok, socket} = :gen_tcp.accept(listen)
    handler = spawn_link(fn -> serve(socket, answer, port) end)
    :ok = :gen_tcp.controlling_process(socket, handler)
    send(handler, :yours)
    loop(listen, answer, port)
  end

  defp serve(socket, answer, port) do
    receive do
      :yours -> requests(socket, answer, port)
    end
  end

  defp requests(socket, answer, port) do
    with {:ok, method, path, headers} <- head(socket),
         {:ok, body} <- body(socket, headers) do
      request = %{method: method, path: path, headers: headers, body: body, port: port}

      socket
      |> write(answer.(request))
      |> next(socket, answer, port)
    else
      _closed -> :gen_tcp.close(socket)
    end
  end

  defp next(:closed, socket, _answer, _port), do: :gen_tcp.close(socket)
  defp next(_written, socket, answer, port), do: requests(socket, answer, port)

  defp head(socket) do
    :ok = :inet.setopts(socket, packet: :http_bin)

    case :gen_tcp.recv(socket, 0) do
      {:ok, {:http_request, method, {:abs_path, path}, _version}} ->
        with {:ok, headers} <- headers(socket, %{}), do: {:ok, to_string(method), path, headers}

      _other ->
        :closed
    end
  end

  defp headers(socket, acc) do
    case :gen_tcp.recv(socket, 0) do
      {:ok, {:http_header, _, name, _, value}} ->
        headers(socket, Map.put(acc, name |> to_string() |> String.downcase(), value))

      {:ok, :http_eoh} ->
        {:ok, acc}

      _other ->
        :closed
    end
  end

  defp body(socket, headers) do
    :ok = :inet.setopts(socket, packet: :raw)

    case Integer.parse(Map.get(headers, "content-length", "0")) do
      {0, _rest} -> {:ok, ""}
      {length, _rest} -> :gen_tcp.recv(socket, length)
      :error -> {:ok, ""}
    end
  end

  defp write(_socket, :hang) do
    receive do
      :never -> :ok
    end
  end

  defp write(_socket, :closed), do: :closed

  defp write(socket, {:chunked, status, headers, chunks}) do
    pieces(socket, status, headers, chunks)
    :gen_tcp.send(socket, "0\r\n\r\n")
  end

  defp write(socket, {:broken, status, headers, chunks}) do
    pieces(socket, status, headers, chunks)
    :closed
  end

  defp write(socket, {status, headers, body}) do
    length = {"content-length", Integer.to_string(IO.iodata_length(body))}
    :gen_tcp.send(socket, [status_line(status), lines([length | headers]), "\r\n", body])
  end

  defp pieces(socket, status, headers, chunks) do
    :ok =
      :gen_tcp.send(socket, [
        status_line(status),
        lines([{"transfer-encoding", "chunked"} | headers]),
        "\r\n"
      ])

    Enum.each(chunks, fn chunk ->
      :gen_tcp.send(socket, [
        Integer.to_string(IO.iodata_length(chunk), 16),
        "\r\n",
        chunk,
        "\r\n"
      ])
    end)
  end

  defp status_line(status), do: "HTTP/1.1 #{status} #{reason(status)}\r\n"

  defp lines(headers), do: Enum.map(headers, fn {name, value} -> "#{name}: #{value}\r\n" end)

  defp reason(200), do: "OK"
  defp reason(201), do: "Created"
  defp reason(202), do: "Accepted"
  defp reason(302), do: "Found"
  defp reason(400), do: "Bad Request"
  defp reason(401), do: "Unauthorized"
  defp reason(429), do: "Too Many Requests"
  defp reason(_status), do: "Error"
end
