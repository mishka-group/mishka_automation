# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Net.Pinned do
  @moduledoc """
  The Req adapter of `MishkaAutomation.StepType.Net`: the finished request goes to the address the
  check answered (`:net_address` of its private map) and not to its name, which still names the
  server for TLS and in `Host` (`MishkaCmsCore.Runtime.SafeFetch.request/2`). As an adapter it runs
  after the request's own steps, so a connection's sign-in reads the address as it was typed.
  """

  alias MishkaCmsCore.Runtime.SafeFetch

  @doc "Sends `request` to its checked address, as Req asks an adapter to."
  @spec run(Req.Request.t()) :: {Req.Request.t(), Req.Response.t() | Exception.t()}
  def run(%{url: url} = request) do
    address = Req.Request.get_private(request, :net_address)

    options = [
      method: request.method,
      headers: request.headers,
      body: request.body,
      into: request.into,
      receive_timeout: request.options[:receive_timeout],
      connect_options: request.options[:connect_options],
      raw: true,
      retry: false,
      redirect: false
    ]

    case url |> target(address) |> SafeFetch.request(options) do
      {:ok, response} -> {request, response}
      {:error, exception} -> {request, exception}
    end
  end

  defp target(%URI{host: host} = url, address) do
    %{
      url: URI.to_string(%{url | host: address |> :inet.ntoa() |> to_string()}),
      host: host,
      address: address,
      connect_options: [hostname: host] ++ family(address)
    }
  end

  defp family(address) when tuple_size(address) == 8, do: [transport_opts: [inet6: true]]
  defp family(_address), do: []
end
