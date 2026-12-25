# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Test.StandInSite do
  @moduledoc """
  A site that is not there: it answers the runner's calls through the `plug` option of Req, so
  nothing leaves the machine. The process that made it gets `{call, body, conn}` for each one.
  """

  alias MishkaRunner.{Loop, Pairing}

  @site "https://site.test"
  @machine "019b4c1e-0a51-7c55-9d1e-4f1f5e0a1c01"
  @key "machine-key-of-the-stand-in"

  defstruct [:queue, :owner, :private_key, :pairing]

  @doc "A site with one machine paired to it."
  def new do
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)
    {:ok, queue} = Agent.start_link(fn -> %{} end)

    %__MODULE__{
      queue: queue,
      owner: self(),
      private_key: private,
      pairing: %Pairing{
        site: @site,
        machine: @machine,
        name: "desk",
        key: @key,
        public_key: public
      }
    }
  end

  @doc "The options of Req that reach it."
  def http(site), do: [plug: &answer(&1, site)]

  @doc """
  What it answers to the next `call`: a status and a body, once. The reference it returns comes back
  as `{ref, body, conn}` when the answer was given.
  """
  def answers(site, call, status, body) do
    ref = make_ref()

    Agent.update(
      site.queue,
      &Map.update(&1, call, [{ref, status, body}], fn q -> q ++ [{ref, status, body}] end)
    )

    ref
  end

  @doc "Hands out `work` and `orders` at a heartbeat that comes at once."
  def hand(site, work, orders \\ []) do
    ref = answers(site, "poll", 200, poll(work, orders))
    Loop.ask()
    ref
  end

  @doc """
  Hands out `work` and waits until the runner dealt with it, since it asks again only after that.
  Answers what it asked with then. `orders` are sent both times, as a site does until it hears of them.
  """
  def handed(site, work, orders \\ []) do
    wait_for(hand(site, work, orders))
    wait_for(hand(site, [], orders))
  end

  defp wait_for(ref) do
    receive do
      {^ref, asked, conn} -> {asked, conn}
    after
      10_000 -> raise "The runner did not ask."
    end
  end

  defp poll(work, orders),
    do: %{
      machine: %{name: "desk", paused: false, at_once: 2},
      work: work,
      orders: orders,
      every: 60
    }

  @doc "One sealed piece of work, with `changes` to the usual one."
  def work(site, changes \\ %{}) do
    body =
      %{
        machine: @machine,
        task: id(),
        attempt: 1,
        kind: "start",
        agent: "claude_code",
        box: "open",
        repository: "https://code.test/shop",
        base: String.duplicate("a", 40),
        branch: "agent/12-fix-the-search",
        prompt: "work on it",
        minutes: 45,
        dollars: 2.5,
        hosts: [],
        hub: "https://site.test/mcp/dev",
        number: id(),
        ends: System.os_time(:second) + 120
      }
      |> Map.merge(Map.new(changes))
      |> JSON.encode!()

    %{body: body, signature: sign(body, site.private_key), token: "token-of-one-task"}
  end

  @doc "One sealed round of checks of `patch`, with `changes` to the usual one, and the patch to fetch."
  def check(site, patch, changes) do
    body =
      %{
        kind: "check",
        machine: @machine,
        task: id(),
        attempt: 1,
        round: 1,
        box: "container",
        repository: "https://code.test/shop",
        base: String.duplicate("a", 40),
        patch: %{
          sha256: Base.encode16(:crypto.hash(:sha256, patch), case: :lower),
          bytes: byte_size(patch)
        },
        setup: [],
        checks: [],
        first: nil,
        minutes: 5,
        hosts: [],
        number: id(),
        ends: System.os_time(:second) + 120
      }
      |> Map.merge(Map.new(changes))
      |> JSON.encode!()

    answers(site, "patch", 200, {:bytes, patch})
    %{body: body, signature: sign(body, site.private_key)}
  end

  def sign(body, private_key),
    do: :eddsa |> :crypto.sign(:none, body, [private_key, :ed25519]) |> Base.encode64()

  def id do
    hex = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)
    Regex.replace(~r/(.{8})(.{4})(.{4})(.{4})(.{12})/, hex, "\\1-\\2-\\3-\\4-\\5")
  end

  @doc "The task of `work`."
  def task(work), do: JSON.decode!(work.body)["task"]

  defp answer(conn, site) do
    {:ok, body, conn} = Plug.Conn.read_body(conn)
    "/automation/runner/" <> call = conn.request_path

    {ref, status, answer} = Agent.get_and_update(site.queue, &next(&1, call))
    for name <- [call, ref], do: send(site.owner, {name, JSON.decode!(body), conn})

    case answer do
      {:bytes, bytes} -> Plug.Conn.send_resp(conn, status, bytes)
      json -> conn |> Plug.Conn.put_status(status) |> Req.Test.json(json)
    end
  end

  defp next(queue, call) do
    case queue[call] do
      [next | rest] -> {next, Map.put(queue, call, rest)}
      _none -> {{nil, 200, usual(call)}, queue}
    end
  end

  defp usual("poll"), do: poll([], [])
  defp usual(_report), do: %{orders: []}
end
