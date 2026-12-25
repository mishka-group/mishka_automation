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
  | `POST /automation/runner/report` | `MishkaAutomation.Coding.Report`, or `MishkaAutomation.Coding.Push.Told` | `200` with `orders` |
  | `POST /automation/runner/patch` | `task`, `attempt` and `round` | `200` with the bytes an agent handed in |
  | `POST /automation/runner/checked` | `MishkaAutomation.Coding.Checks.Told` | `200` with `orders` |
  | `POST /automation/coding/submits/:token` | what `git format-patch` wrote | `200` with what arrived |

  All but the first and the last need `authorization: Bearer <key>`; `poll` is asked every `every`
  seconds. `work` holds signed work: tasks (`MishkaAutomation.Coding.Dispatch`), each with the token of its
  agent, and rounds of checks for the server runner alone (`MishkaAutomation.Coding.Checks.Runner`). The last one is where an
  agent sends its commits, with the address `tasks.submit` made for it (`MishkaAutomation.Coding.Checks`):
  no key, one use, ten minutes. No answer may be kept (`cache-control: no-store`).

  | Answer | When |
  |---|---|
  | `400` | the body is not the shape |
  | `401` | the key does not work, or not any more: the runner stops and has to be paired again |
  | `404` | the code or the address is wrong, used or late, which all read the same; or the plugin is off |
  | `413` | the body is over #{64} KiB, #{3} MB for `checked` and `report`, 2 MB for commits |
  | `415` | commits that do not come as `application/octet-stream` |
  | `422` | what was sent is not what git writes, with `error` as a sentence |
  | `429` | too many calls, with `retry-after` |

  The site is the address's own, so a key of one site is nothing on another. Its routes write no log
  line, since the pairing code is in a body.
  """

  use Phoenix.Controller, formats: [:json]
  use Gettext, backend: MishkaCmsCore.Gettext
  import Plug.Conn

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.{Checks, Dispatch, Machines, Push, Report}
  alias MishkaAutomation.Coding.Checks.{Patch, Round}
  alias MishkaAutomation.Coding.Machines.Hello
  alias MishkaAutomation.Hub.Auth
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaCmsCore.Runtime.States.RateLimitState

  @bytes 64 * 1024
  @checked_bytes 3_000_000
  @reports 120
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
      %{work: work, orders: orders} = Dispatch.todo(machine, hello)

      reply(conn, 200, %{
        machine: %{
          name: to_string(machine.name),
          paused: not is_nil(machine.paused_at),
          at_once: machine.at_once
        },
        work: work,
        orders: orders,
        every: @every
      })
    else
      problem -> refuse(conn, problem)
    end
  end

  @doc "Hears how far the agent of a task is."
  def report(conn, _params) do
    with {:ok, site_id} <- site(conn),
         :ok <- small(conn, @checked_bytes),
         {:ok, machine} <- machine(conn, site_id),
         :ok <- left("coding:report:" <> machine.id, @reports * machine.at_once),
         {:ok, orders} <- told(machine, conn.body_params) do
      reply(conn, 200, %{orders: orders})
    else
      problem -> refuse(conn, problem)
    end
  end

  defp told(machine, %{"kind" => "push"} = said) do
    with {:ok, told} <- Push.Told.builder(said) do
      Dispatch.Pushes.told(machine, told)
      {:ok, []}
    end
  end

  defp told(machine, said) do
    with {:ok, report} <- Report.builder(said),
         do: {:ok, Dispatch.Told.report(machine, report)}
  end

  @doc "Hands out what an agent handed in: to the server runner that checks it, and to the machine that pushes it."
  def patch(conn, _params) do
    with {:ok, site_id} <- site(conn),
         :ok <- small(conn),
         {:ok, machine} <- machine(conn, site_id),
         :ok <- left("coding:patch:" <> machine.id, @polls),
         {:ok, asks} <- Round.builder(conn.body_params),
         {:ok, bytes} <- bytes(machine, asks) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_content_type("application/octet-stream", nil)
      |> send_resp(200, bytes)
    else
      problem -> refuse(conn, problem)
    end
  end

  defp bytes(%{kind: :server} = machine, asks), do: Checks.Runner.patch(machine, asks)
  defp bytes(machine, asks), do: Dispatch.Pushes.patch(machine, asks)

  @doc "Hears what the checks of a round said."
  def checked(conn, _params) do
    with {:ok, site_id} <- site(conn),
         :ok <- small(conn, @checked_bytes),
         {:ok, machine} <- machine(conn, site_id),
         :ok <- left("coding:checked:" <> machine.id, @reports),
         {:ok, told} <- Checks.Told.builder(conn.body_params) do
      reply(conn, 200, %{orders: Checks.Runner.checked(machine, told)})
    else
      problem -> refuse(conn, problem)
    end
  end

  @doc "Takes the commits of an agent. The address is looked at before a byte of them is read."
  def hand_in(conn, %{"token" => token}) do
    address = "coding:hand_in:#{Auth.address(conn)}"

    with {:ok, site_id} <- site(conn),
         true <- RateLimitState.get(address, @minute) < @wrong_keys || :slow_down,
         {:ok, _submit} <- waiting(site_id, token, address),
         {:ok, bytes, conn} <- commits(conn),
         {:ok, submit} <- Checks.arrive(site_id, token, bytes) do
      reply(conn, 200, %{
        commits: length(submit.subjects),
        files: length(submit.files),
        added: submit.added,
        removed: submit.removed,
        next: gettext("Call tasks.submit again to hear what the checks say.")
      })
    else
      {:error, sentence} when is_binary(sentence) -> reply(conn, 422, %{error: sentence})
      problem -> refuse(conn, problem)
    end
  end

  # Wrong addresses are counted, as wrong keys are.
  defp waiting(site_id, token, address) do
    with {:error, :gone} <- Checks.waiting(site_id, token) do
      RateLimitState.inc(address, @minute)
      :none
    end
  end

  # Read here, piece by piece, so no more than the cap is ever in memory.
  defp commits(conn) do
    with ["application/octet-stream" <> _rest] <- get_req_header(conn, "content-type"),
         :ok <- small(conn, Patch.most_bytes()),
         {:ok, bytes, conn} <- read_body(conn, length: Patch.most_bytes()) do
      {:ok, bytes, conn}
    else
      :too_large -> :too_large
      {:more, _part, _conn} -> :too_large
      {:error, _closed} -> :bad
      _other_type -> :other_type
    end
  end

  defp site(%{assigns: %{current_site: %{id: site_id}}}) do
    case Coding.on?(site_id) do
      true -> {:ok, site_id}
      false -> :off
    end
  end

  defp site(_conn), do: :off

  defp small(conn, most \\ @bytes) do
    with [length] <- get_req_header(conn, "content-length"),
         {bytes, ""} when bytes > most <- Integer.parse(length) do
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

  defp refuse(conn, gone) when gone in [:none, {:error, :gone}],
    do: reply(conn, 404, %{error: "not_valid"})

  defp refuse(conn, :other_type), do: reply(conn, 415, %{error: "application/octet-stream"})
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
