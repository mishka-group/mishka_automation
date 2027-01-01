# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Test.Upstream do
  @moduledoc """
  A maker of models that is not there: a small server on this machine. The process that made it gets
  `{:asked, line, headers, body}` for each request, and the function answers on the raw socket.
  """

  @doc """
  Starts one that answers each request with `answer.(send)`. With `:tls`, options of `:ssl`, it speaks TLS. With
  `:kept` it leaves a connection open after its answer, and closes it once something more comes on it: the site
  whose time for a quiet connection ends just then.
  """
  def start(answer, opts \\ []) do
    owner = self()
    {transport, given} = if tls = opts[:tls], do: {:ssl, tls}, else: {:gen_tcp, []}
    options = [:binary, ip: {127, 0, 0, 1}, active: false, packet: :raw] ++ given
    {:ok, listen} = transport.listen(0, options)
    accept = {Task, fn -> accept({transport, opts[:kept] == true}, listen, answer, owner) end}
    ExUnit.Callbacks.start_supervised!(accept, id: opts[:id] || __MODULE__)
    port(transport, listen)
  end

  defp port(:ssl, listen), do: listen |> :ssl.sockname() |> elem(1) |> elem(1)
  defp port(:gen_tcp, listen), do: listen |> :inet.port() |> elem(1)

  defp accept({transport, _kept?} = how, listen, answer, owner) do
    with {:ok, socket} <- taken(transport, listen) do
      pid =
        spawn(fn ->
          receive do
            :yours -> serve(how, socket, answer, owner)
          end
        end)

      transport.controlling_process(socket, pid)
      send(pid, :yours)
    end

    accept(how, listen, answer, owner)
  end

  defp taken(:gen_tcp, listen), do: :gen_tcp.accept(listen)

  defp taken(:ssl, listen) do
    with {:ok, socket} <- :ssl.transport_accept(listen), do: :ssl.handshake(socket)
  end

  defp serve({transport, kept?}, socket, answer, owner) do
    {head, body} = read(transport, socket, "")
    [line | headers] = String.split(head, "\r\n")
    headers = Map.new(headers, &(&1 |> String.split(": ", parts: 2) |> List.to_tuple()))
    send(owner, {:asked, line, headers, body})
    answer.(&transport.send(socket, &1))
    if kept?, do: transport.recv(socket, 0)
    transport.close(socket)
  end

  defp read(transport, socket, said) do
    with [head, body] <- String.split(said, "\r\n\r\n", parts: 2),
         true <- byte_size(body) >= announced(head) do
      {head, body}
    else
      _more ->
        {:ok, data} = transport.recv(socket, 0)
        read(transport, socket, said <> data)
    end
  end

  defp announced(head) do
    case Regex.run(~r/content-length: (\d+)/i, head) do
      [_all, length] -> String.to_integer(length)
      nil -> 0
    end
  end

  @doc "A whole answer: `body` as JSON, or as it is when it is text."
  def whole(status, body, headers \\ "") do
    body = if is_binary(body), do: body, else: JSON.encode!(body)

    "HTTP/1.1 #{status} Any\r\ncontent-type: application/json\r\n#{headers}content-length: #{byte_size(body)}\r\n\r\n#{body}"
  end

  @doc "The head of a streamed answer; `event/1` makes each of its events, and the end is the socket's."
  def stream,
    do: "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\nconnection: close\r\n\r\n"

  def event(data), do: "data: #{if is_binary(data), do: data, else: JSON.encode!(data)}\n\n"
end
