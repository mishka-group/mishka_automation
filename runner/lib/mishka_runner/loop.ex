# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Loop do
  @moduledoc """
  What a runner does while it runs: every few seconds it asks its site for work and orders
  (`MishkaRunner.Site.poll/3`), which is its heartbeat too. How many seconds is the site's answer
  (`every`), from 1 to 60.

  Work is checked first (`MishkaRunner.Envelope.open/4`). What is not signed for this machine is
  dropped with a line in the log, and the site hears nothing of it. Signed work this machine cannot
  do ends at once, with the reason: no such agent, no such box, or as many tasks as it may do.

  The number of each piece of work is written down before the work starts, for a day past its end, so
  a repeat is refused after a restart too.

  At its start it goes on with every try that was not over (`MishkaRunner.Session`), and sweeps the
  folders of tasks that ended two weeks ago.

  When the site says the key works no more, the pairing is removed and everything ends: the
  supervisor of `start/1` stops with `:shutdown`.
  """

  use GenServer, restart: :transient, significant: true

  require Logger

  alias MishkaRunner.{Agent, Box, Envelope, Home, Pairing, Session, Site, Try}

  @day 86_400
  @kept_days 14

  @doc """
  Starts it with its sessions. `opts`: `:home`, `:pairing`, and for a test `:http` (the options of
  Req), `:grace`, `:report_ms` and `:retry_ms`.
  """
  @spec start(keyword()) :: Supervisor.on_start()
  def start(opts) do
    Supervisor.start_link(
      [
        {Registry, keys: :unique, name: MishkaRunner.Sessions},
        {DynamicSupervisor, name: MishkaRunner.Working},
        {__MODULE__, opts}
      ],
      strategy: :one_for_all,
      auto_shutdown: :any_significant
    )
  end

  @doc "Asks the site now, besides the times it does so by itself."
  @spec ask() :: :ok
  def ask, do: GenServer.cast(__MODULE__, :ask)

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    shared = %{
      home: Keyword.fetch!(opts, :home),
      pairing: Keyword.fetch!(opts, :pairing),
      http: Keyword.get(opts, :http, []),
      grace: Keyword.get(opts, :grace, 10),
      report_ms: Keyword.get(opts, :report_ms, 1_000),
      retry_ms: Keyword.get(opts, :retry_ms, 5_000),
      loop: self()
    }

    loop = %{
      shared: shared,
      numbers: numbers(shared.home),
      polling: nil,
      timer: nil,
      again?: false,
      trouble: nil
    }

    {:ok, loop, {:continue, :begin}}
  end

  defp numbers(home) do
    case Home.read(Path.join(home, "numbers")) do
      {:ok, %{} = numbers} -> numbers
      _none -> %{}
    end
  end

  @impl true
  def handle_continue(:begin, loop) do
    for folder <- Path.wildcard(Session.folder(loop.shared.home, "*")),
        {:ok, try} <- [Try.read(folder)],
        do: go_on(try, folder, loop)

    {:noreply, poll(loop)}
  end

  defp go_on(%{finished: nil, envelope: %{task: task}}, _folder, loop), do: begin(task, loop)

  defp go_on(%{finished: at}, folder, _loop) do
    if now() - at > @kept_days * @day, do: File.rm_rf!(folder)
  end

  defp begin(task, loop) do
    {:ok, _pid} =
      DynamicSupervisor.start_child(MishkaRunner.Working, {Session, {loop.shared, task}})
  end

  defp poll(%{shared: shared} = loop) do
    asks = %{
      "version" => MishkaRunner.version(),
      "agents" => Map.keys(Agent.all()),
      "boxes" => Map.keys(Box.all()),
      "sessions" => for(one <- Session.all(), do: Map.take(one, [:task, :attempt]))
    }

    polling = Task.async(Site, :poll, [shared.pairing, asks, shared.http])
    %{loop | polling: polling.ref}
  end

  @impl true
  def handle_cast(:ask, %{polling: nil} = loop) do
    Process.cancel_timer(loop.timer)
    {:noreply, poll(loop)}
  end

  def handle_cast(:ask, loop), do: {:noreply, %{loop | again?: true}}

  @impl true
  def handle_info(:poll, loop), do: {:noreply, poll(loop)}
  def handle_info({:orders, orders}, loop), do: {:noreply, obey(orders, loop)}
  def handle_info(:unpaired, loop), do: unpaired(loop)

  def handle_info({ref, answer}, %{polling: ref} = loop) do
    Process.demonitor(ref, [:flush])
    answered(answer, %{loop | polling: nil})
  end

  def handle_info(_late, loop), do: {:noreply, loop}

  defp answered({:ok, answer}, loop) do
    Home.write!(Path.join(loop.shared.home, "status"), %{"answered" => now()})
    if loop.trouble, do: Logger.info("The site answers again.")
    at_once = get_in(answer, ["machine", "at_once"]) || 1

    new_loop =
      answer
      |> Map.get("work", [])
      |> Enum.reduce(%{loop | trouble: nil}, &take(&1, at_once, &2))

    answer |> Map.get("orders", []) |> obey(new_loop) |> next(answer["every"])
  end

  defp answered({:error, :unpaired}, loop), do: unpaired(loop)

  defp answered({:error, why}, loop) do
    if loop.trouble != why, do: Logger.warning("#{why} It is asked again.")
    next(%{loop | trouble: why}, nil)
  end

  defp next(%{again?: true} = loop, _every), do: {:noreply, poll(%{loop | again?: false})}

  defp next(loop, every) do
    seconds = if is_integer(every), do: every |> max(1) |> min(60), else: 10
    {:noreply, %{loop | timer: Process.send_after(self(), :poll, seconds * 1_000)}}
  end

  defp unpaired(loop) do
    Logger.error("The site does not know this machine any more. Pair it again.")
    Pairing.forget(loop.shared.home)
    {:stop, {:shutdown, :unpaired}, loop}
  end

  ## Work

  defp take(sealed, at_once, loop) do
    case Envelope.open(sealed, loop.shared.pairing, now(), &is_map_key(loop.numbers, &1)) do
      {:ok, envelope} ->
        new_loop = used(envelope, loop)
        place(envelope, sealed, at_once, new_loop)
        new_loop

      {:error, refusal} ->
        Logger.warning("Work was refused: #{refusal}.")
        loop
    end
  end

  defp used(envelope, loop) do
    numbers =
      loop.numbers
      |> Map.reject(fn {_number, ends} -> ends + @day < now() end)
      |> Map.put(envelope.number, envelope.ends)

    Home.write!(Path.join(loop.shared.home, "numbers"), numbers)
    %{loop | numbers: numbers}
  end

  defp place(envelope, sealed, at_once, loop) do
    sessions = Session.all()
    try = Try.new(sealed["body"], envelope, now())

    cond do
      Enum.any?(sessions, &(&1.task == envelope.task)) ->
        Logger.warning("The task #{envelope.task} is at work already.")

      Enum.count(sessions, &(not &1.ended?)) >= at_once ->
        started(full(try), nil, loop)

      true ->
        started(try, sealed["token"], loop)
    end
  end

  defp full(try),
    do: %{try | ended: "failed", why: "This machine does as many tasks as it may already."}

  defp started(try, token, loop) do
    folder = Session.folder(loop.shared.home, try.envelope.task)
    if is_binary(token), do: Home.write!(Path.join(folder, "token"), token)
    Try.keep(try, folder)
    begin(try.envelope.task, loop)
  end

  ## Orders

  defp obey(orders, loop) do
    attempts = Map.new(Session.all(), &{&1.task, &1.attempt})
    Enum.each(orders, &order(&1, attempts))
    loop
  end

  defp order(%{"order" => order, "task" => task, "attempt" => attempt} = given, attempts)
       when :erlang.map_get(task, attempts) == attempt do
    case order do
      "stop" -> Session.stop(task, given["why"] || "It was stopped on the site.")
      "restart" -> Session.restart(task)
      _unknown -> Logger.warning("The order #{inspect(order)} is not known here.")
    end
  end

  # An order for a try that is over here already.
  defp order(_given, _attempts), do: :ok

  defp now, do: System.os_time(:second)
end
