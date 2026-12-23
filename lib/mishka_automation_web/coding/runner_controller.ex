# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.RunnerController do
  @moduledoc """
  The runner's door (#24, #71, ADR 0059): what the runner program on a machine calls. It calls out
  to the site's own address and nothing calls it, so a machine opens no port.

  | Call | Body | Answer |
  |---|---|---|
  | `POST /automation/runner/pair` | `code` and `MishkaAutomation.Coding.Machines.Hello` | `200` with `machine`, `name`, `key`, `public_key` and `hub` |
  | `POST /automation/runner/poll` | the same without a code | `200` with `machine`, `work`, `orders` and `every` |

  `poll` needs `authorization: Bearer <key>` and is asked every `every` seconds. `work` holds signed
  envelopes (`MishkaAutomation.Coding.Envelope`), none until tasks are sent to runners. The two
  answers that hand something out say `cache-control: no-store`.

  | Answer | When |
  |---|---|
  | `400` | the body is not the shape |
  | `401` | the key does not work, or not any more: the runner stops and has to be paired again |
  | `404` | the code is wrong, used or late, which all read the same; or the plugin is off |
  | `413` | the body is over #{64} KiB |
  | `429` | too many calls, with `retry-after` |

  The site is the address's own, so a key of one site is nothing on another. Its routes write no log
  line, since the pairing code is in a body.
  """

  use Phoenix.Controller, formats: [:json]
  import Plug.Conn

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Machines
  alias MishkaAutomation.Coding.Machines.Hello
  alias MishkaAutomation.Hub.Auth
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaCmsCore.Runtime.States.RateLimitState

  @bytes 64 * 1024
  @every 10
  @polls 30
  @wrong_keys 20
  @minute to_timeout(minute: 1)

  @doc "Trades a pairing code for the runner's key."
  def pair(conn, _params) do
    with {:ok, site_id} <- site(conn),
         :ok <- small(conn),
         {code, said} when is_binary(code) <- Map.pop(conn.body_params, "code"),
         {:ok, hello} <- hello(said),
         {:ok, machine} <- Machines.pair_runner(site_id, Auth.address(conn), code, hello) do
      reply(conn, 200, %{
        machine: machine.id,
        name: to_string(machine.name),
        key: machine.__metadata__.key,
        public_key: machine.__metadata__.public_key,
        hub: hub(site_id)
      })
    else
      {:error, sentence} when is_binary(sentence) -> reply(conn, 404, %{error: "not_valid"})
      problem -> refuse(conn, problem)
    end
  end

  @doc "Hears a runner and answers what it should do."
  def poll(conn, _params) do
    with {:ok, site_id} <- site(conn),
         :ok <- small(conn),
         {:ok, machine} <- machine(conn, site_id),
         :ok <- left("coding:poll:" <> machine.id, @polls),
         {:ok, hello} <- hello(conn.body_params),
         {:ok, machine} <- Machines.heard(machine, hello) do
      reply(conn, 200, %{
        machine: %{
          name: to_string(machine.name),
          paused: not is_nil(machine.paused_at),
          at_once: machine.at_once
        },
        work: [],
        orders: [],
        every: @every
      })
    else
      problem -> refuse(conn, problem)
    end
  end

  defp site(%{assigns: %{current_site: %{id: site_id}}}) do
    case Coding.on?(site_id) do
      true -> {:ok, site_id}
      false -> :off
    end
  end

  defp site(_conn), do: :off

  defp small(conn) do
    with [length] <- get_req_header(conn, "content-length"),
         {bytes, ""} when bytes > @bytes <- Integer.parse(length) do
      :too_large
    else
      _small -> :ok
    end
  end

  # Wrong keys are counted for the address, so nobody tries them at leisure.
  defp machine(conn, site_id) do
    counter = "coding:key:#{site_id}:#{Auth.address(conn)}"

    with true <- RateLimitState.get(counter, @minute) < @wrong_keys || :slow_down,
         ["Bearer " <> key] <- get_req_header(conn, "authorization"),
         %{} = machine <- Machines.of_key(site_id, key) do
      {:ok, machine}
    else
      :slow_down ->
        :slow_down

      _no_key ->
        RateLimitState.inc(counter, @minute)
        :no_key
    end
  end

  defp left(counter, most) do
    case RateLimitState.hit(counter, @minute, most) do
      {:allow, _count} -> :ok
      _full -> :slow_down
    end
  end

  defp hello(said) do
    case Hello.builder(said) do
      {:ok, hello} -> {:ok, hello}
      {:error, _problems} -> :bad
    end
  end

  defp hub(site_id), do: site_id |> Facts.origin() |> Facts.address("dev")

  defp refuse(conn, :off), do: reply(conn, 404, %{error: "off"})
  defp refuse(conn, :too_large), do: reply(conn, 413, %{error: "too_large"})
  defp refuse(conn, :no_key), do: reply(conn, 401, %{error: "not_paired"})

  defp refuse(conn, :slow_down) do
    conn
    |> put_resp_header("retry-after", "60")
    |> reply(429, %{error: "slow_down"})
  end

  defp refuse(conn, _not_the_shape), do: reply(conn, 400, %{error: "bad_request"})

  defp reply(conn, status, body) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_status(status)
    |> json(body)
  end
end
