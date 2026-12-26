# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Net.Pinned do
  @moduledoc """
  The Req adapter of `MishkaAutomation.StepType.Net`: the finished request goes to the address the
  check answered (`:net_address` of its private map) and not to its name, which still names the
  server for TLS and in `Host` (`MishkaCmsCore.Runtime.SafeFetch.request/2`). As an adapter it runs
  after the request's own steps, so a connection's sign-in reads the address as it was typed.

  A model call is sent by a library (ReqLLM), by Req or, for a stream, by Finch: `options/2`
  gives the first this adapter, and `finch/4` changes the second's request the same way
  (`MishkaAutomation.AI.Auth`).
  """

  alias MishkaCmsCore.Runtime.SafeFetch

  # A stream's pool holds its one connection, and stops by itself once it was idle this long.
  @pool [size: 1, count: 1, pool_max_idle_time: 60_000]

  @doc """
  The Req options `options` of a request a library sends, made to go to `address`: this adapter,
  and a Req plugin that hands it the address. Its `connect_options` and its own plugins stay.
  """
  @spec options(keyword(), :inet.ip_address()) :: keyword()
  def options(options, address) do
    {plugins, options} = Keyword.pop_values(options, :plugins)
    told = &Req.Request.put_private(&1, :net_address, address)
    options ++ [adapter: __MODULE__, plugins: [told | Enum.concat(plugins)]]
  end

  @doc """
  `request` of the Finch instance `finch` sent to `address` over a pool of its own, whose
  connection names the request's host for TLS and in `Host`; `connect` is Req's `connect_options`.
  """
  @spec finch(Finch.Request.t(), atom(), :inet.ip_address(), keyword()) :: Finch.Request.t()
  def finch(%Finch.Request{scheme: scheme, port: port} = request, finch, address, connect) do
    tag = make_ref()
    host = literal(address)
    pinned = pinned(request.host, address)

    transport =
      Keyword.merge(connect[:transport_opts] || [], pinned[:transport_opts] || [])

    options =
      [
        connect_options:
          connect |> Keyword.merge(pinned) |> Keyword.put(:transport_opts, transport)
      ]
      |> Req.Finch.pool_options()
      |> Keyword.merge(@pool)

    :ok = Finch.start_pool(finch, Finch.Pool.from_name({scheme, host, port, tag}), options)
    %{request | host: host, pool_tag: tag}
  end

  @doc "Sends `request` to its checked address, as Req asks an adapter to."
  @spec run(Req.Request.t()) :: {Req.Request.t(), Req.Response.t() | Exception.t()}
  def run(%{url: url} = request) do
    address = Req.Request.get_private(request, :net_address)

    given = [
      method: request.method,
      headers: request.headers,
      body: request.body,
      into: request.into,
      receive_timeout: request.options[:receive_timeout],
      request_timeout: request.options[:request_timeout],
      connect_options: request.options[:connect_options],
      raw: true,
      retry: false,
      redirect: false
    ]

    # What the request left out is Req's to fill in.
    options = Keyword.reject(given, fn {_name, value} -> is_nil(value) end)

    case url |> target(address) |> SafeFetch.request(options) do
      {:ok, response} -> {request, response}
      {:error, exception} -> {request, exception}
    end
  end

  defp target(%URI{host: host} = url, address) do
    %{
      url: URI.to_string(%{url | host: literal(address)}),
      host: host,
      address: address,
      connect_options: pinned(host, address)
    }
  end

  defp literal(address), do: address |> :inet.ntoa() |> to_string()

  defp pinned(host, address), do: [hostname: host] ++ family(address)

  defp family(address) when tuple_size(address) == 8, do: [transport_opts: [inet6: true]]
  defp family(_address), do: []
end
