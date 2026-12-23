# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.DoorController do
  @moduledoc """
  `POST /webhooks/automation_<platform>/<token>`, the address a chat platform calls (#48): one for
  each account of the site the request's host names (`MishkaAutomation.Channels.Accounts.address/2`).
  It hands the raw body and the headers to `MishkaAutomation.Channels.Door` and says its answer.

  | Answer | When |
  |---|---|
  | `200` | kept, or nothing for this site; or the platform's own test of the address, answered as it asks |
  | `401` | not the platform's own request |
  | `400` | no body could be read, or the platform's plugin could not read it |
  | `404` | no such account on this site |
  | `429` | more than 600 requests in a minute, or Automation is off for the site, with `retry-after` |

  What a platform answers is JSON or plain text, whatever type it names, and never a page: it may
  hold a value the request sent.

  The body is handed on byte for byte, since a signature is over the bytes: as
  `MishkaCmsCore.Runtime.Plugs.RawBody` kept it when a parser read a `/webhooks/` request, or read
  here when none did.
  """

  use Phoenix.Controller, formats: []

  import Plug.Conn

  alias MishkaAutomation.Channels.Door
  alias MishkaAutomation.Channels.Platform.Request
  alias MishkaCmsCore.Runtime.Plugs.RawBody

  @most 2_000_000

  @doc "Answers one request of a chat platform, see the moduledoc."
  @spec receive(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def receive(conn, %{"platform" => platform, "token" => token}) do
    with %{} = site <- conn.assigns[:current_site],
         {:ok, body, conn} <- body(conn) do
      site |> Door.open(platform, token, request(conn, body)) |> say(conn)
    else
      nil -> say(:unknown, conn)
      _no_body -> say(:unreadable, conn)
    end
  end

  defp body(conn) do
    case RawBody.raw_body(conn) do
      nil -> read(conn, Plug.Conn.read_body(conn, length: @most))
      body -> {:ok, body, conn}
    end
  end

  defp read(_conn, {:ok, body, conn}) when body != "", do: {:ok, body, conn}
  defp read(_conn, _nothing), do: :none

  defp request(conn, body) do
    {:ok, request} =
      Request.builder(%{body: body, headers: Map.new(conn.req_headers), at: DateTime.utc_now()})

    request
  end

  defp say(:ok, conn), do: send_resp(conn, 200, "")

  defp say({:reply, status, "application/json", body}, conn),
    do:
      conn
      |> plain()
      |> put_resp_content_type("application/json")
      |> resp(status, body)
      |> send_resp()

  defp say({:reply, status, _any_other, body}, conn),
    do: conn |> plain() |> put_status(status) |> text(body)

  defp say(:unknown, conn), do: json(conn, 404, "not_found")
  defp say(:refused, conn), do: json(conn, 401, "refused")
  defp say(:unreadable, conn), do: json(conn, 400, "unreadable")

  defp say({:busy, seconds}, conn),
    do: conn |> put_resp_header("retry-after", to_string(seconds)) |> json(429, "busy")

  defp plain(conn), do: put_resp_header(conn, "x-content-type-options", "nosniff")

  defp json(conn, status, error), do: conn |> put_status(status) |> json(%{error: error})
end
