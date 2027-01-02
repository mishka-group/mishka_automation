# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.AwayTest do
  @moduledoc "Which answers of `MishkaCmsCore.Runtime.SafeFetch` mean that nobody answers now."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Knowledge.Source.Away
  alias MishkaCmsCore.Runtime.SafeFetch

  doctest Away

  @public {93, 184, 215, 14}

  defp download(answer) do
    plug = fn
      conn when is_atom(answer) -> Req.Test.transport_error(conn, answer)
      conn -> Plug.Conn.send_resp(conn, answer, "")
    end

    SafeFetch.download("https://docs.example.com/feed.xml",
      resolver: fn _host -> {:ok, [@public]} end,
      req_options: [plug: plug]
    )
  end

  test "a host that is not found is away, one inside the network is refused" do
    check = &SafeFetch.check("https://docs.example.com/feed.xml", resolver: fn _host -> &1 end)

    assert {:away, _sentence} = {:error, :nxdomain} |> check.() |> Away.told()
    assert {:error, _sentence} = {:ok, [{10, 0, 0, 7}]} |> check.() |> Away.told()
  end

  test "no connection, no answer in time and a 5xx are away, a 4xx answered" do
    for answer <- [:econnrefused, :nxdomain, :closed, :timeout, 500, 502, 503, 504, 599],
        do: assert({:away, _sentence} = answer |> download() |> Away.told())

    for answer <- [401, 403, 404, 410, 429],
        do: assert({:error, _sentence} = answer |> download() |> Away.told())
  end
end
