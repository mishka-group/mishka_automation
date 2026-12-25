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

  Work is an agent's task (`MishkaRunner.Session`) or a round of checks (`MishkaRunner.Check`). At its
  start it removes the boxes the runner before it left, goes on with what was not over, and sweeps the
  folders of tasks that ended two weeks ago.

  An order of the site (`MishkaRunner.Order`) is carried out once, and its id is said at every
  heartbeat while the site still sends it. A push (`MishkaRunner.Push`) takes its time beside the rest, and
  its id is said when it is over. One that was cut off is made again, since a branch that is there already
  with the same files is pushed.

  When the site says the key works no more, the pairing is removed and everything ends: the
  supervisor of `start/1` stops with `:shutdown`.
  """

  use GenServer, restart: :transient, significant: true

  require Logger

  alias MishkaRunner.{
    Agent,
    Agent.Setting,
    Box,
    Check,
    Door,
    Envelope,
    Home,
    Order,
    Pairing,
    Push,
    Session,
    Site,
    Try,
    Workspace
  }

  @day 86_400
  @kept_days 14

  # The site takes no more in one heartbeat. A push to any other named one works all the same.
  @most_places 50

  @doc """
  Starts it with its sessions. `opts`: `:home`, `:pairing`, and for a test `:http` (the options of
  Req), `:find` (`MishkaRunner.Door.find/1`), `:grace`, `:report_ms` and `:retry_ms`.
  """
  @spec start(keyword()) :: Supervisor.on_start()
  def start(opts) do
    Supervisor.start_link(
      [
        {Registry, keys: :unique, name: MishkaRunner.Sessions},
        {Registry, keys: :unique, name: MishkaRunner.Checks},
        {DynamicSupervisor, name: MishkaRunner.Working},
        {Task.Supervisor, name: MishkaRunner.Pushing},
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
      owner: owner(Keyword.fetch!(opts, :home)),
      pairing: Keyword.fetch!(opts, :pairing),
      http: Keyword.get(opts, :http, []),
      find: Keyword.get(opts, :find, &Door.find/1),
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
      trouble: nil,
      done: [],
      pushing: %{}
    }

    {:ok, loop, {:continue, :begin}}
  end

  defp owner(home),
    do:
      :sha256
      |> :crypto.hash(Path.expand(home))
      |> Base.encode16(case: :lower)
      |> String.slice(0, 16)

  defp numbers(home) do
    case Home.read(Path.join(home, "numbers")) do
      {:ok, %{} = numbers} -> numbers
      _none -> %{}
    end
  end

  @impl true
  def handle_continue(:begin, loop) do
    for {_key, box} <- Box.known(), do: box.clear(loop.shared.owner, nil)

    for folder <- Path.wildcard(Session.folder(loop.shared.home, "*")) do
      task = Path.basename(folder)
      with {:ok, try} <- Try.read(folder), do: go_on(try, folder, loop)
      if Check.kept?(Check.folder(loop.shared.home, task)), do: begin(Check, task, loop)
    end

    {:noreply, poll(loop)}
  end

  defp go_on(%{finished: nil, envelope: %{task: task}}, _folder, loop),
    do: begin(Session, task, loop)

  defp go_on(%{finished: at}, folder, _loop) do
    if now() - at > @kept_days * @day, do: Workspace.remove(folder)
  end

  defp begin(module, task, loop) do
    {:ok, _pid} =
      DynamicSupervisor.start_child(MishkaRunner.Working, {module, {loop.shared, task}})
  end

  # Looking for the boxes asks their runtime, so it is not done in the loop.
  defp poll(%{shared: shared} = loop) do
    polling = Task.async(fn -> Site.poll(shared.pairing, asks(loop.done), shared.http) end)
    %{loop | polling: polling.ref}
  end

  # What it says of itself, as the site's `MishkaAutomation.Coding.Machines.Hello` names it.
  defp asks(done) do
    boxes = Box.all()
    found = boxes |> Map.values() |> Agent.found()

    asks = %{
      "version" => MishkaRunner.version(),
      "agents" => Map.keys(found),
      "boxes" => Map.keys(boxes),
      "programs" => programs(found),
      "reach" => for({key, box} <- boxes, do: %{"box" => key, "to" => to_string(box.reach())}),
      "sessions" => for(one <- Session.all(), do: Map.take(one, [:task, :attempt])),
      "done" => done
    }

    {places, _wrong} = Push.Places.read()

    asks
    |> some("checks", for(one <- Check.all(), do: Map.delete(one, :ended?)))
    |> some("pushes", Enum.take(places, @most_places))
  end

  defp some(asks, _name, []), do: asks
  defp some(asks, name, list), do: Map.put(asks, name, list)

  # Of each agent that is in a box: its version, and the model this machine asks when the site names none.
  defp programs(found) do
    for {key, version} <- found do
      setting = Setting.read(Agent.all()[key])

      %{
        "agent" => key,
        "version" => version,
        "model" => setting.model,
        "key" => Setting.key?(setting)
      }
    end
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

  def handle_info({ref, ended}, %{pushing: pushing} = loop) when is_map_key(pushing, ref) do
    Process.demonitor(ref, [:flush])
    {:noreply, over(ended, pushing[ref], %{loop | pushing: Map.delete(pushing, ref)})}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, loop),
    do: {:noreply, %{loop | pushing: Map.delete(loop.pushing, ref)}}

  def handle_info(_late, loop), do: {:noreply, loop}

  defp answered({:ok, answer}, loop) do
    Home.write!(Path.join(loop.shared.home, "status"), %{"answered" => now()})
    if loop.trouble, do: Logger.info("The site answers again.")
    at_once = get_in(answer, ["machine", "at_once"]) || 1

    new_loop =
      answer
      |> Map.get("work", [])
      |> Enum.reduce(%{loop | trouble: nil}, &take(&1, at_once, &2))

    orders = Map.get(answer, "orders", [])

    # An id the site sends no more was heard there.
    still = for %{"id" => id} <- orders, id in new_loop.done, do: id
    orders |> obey(%{new_loop | done: still}) |> next(answer["every"])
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
    case open(sealed, loop) do
      {:ok, %Push.Work{}} ->
        Logger.warning("Work was refused: a push comes as an order.")
        loop

      {:ok, envelope} ->
        new_loop = used(envelope, loop)
        place(envelope, sealed, at_once, new_loop)
        new_loop

      {:error, refusal} ->
        Logger.warning("Work was refused: #{refusal}.")
        loop
    end
  end

  defp open(sealed, loop),
    do: Envelope.open(sealed, loop.shared.pairing, now(), &is_map_key(loop.numbers, &1))

  defp used(envelope, loop) do
    numbers =
      loop.numbers
      |> Map.reject(fn {_number, ends} -> ends + @day < now() end)
      |> Map.put(envelope.number, envelope.ends)

    Home.write!(Path.join(loop.shared.home, "numbers"), numbers)
    %{loop | numbers: numbers}
  end

  @full "This machine does as many tasks as it may already."

  defp place(%Check.Work{task: task} = work, sealed, at_once, loop) do
    if Enum.any?(Check.all(), &(&1.task == task)) do
      Logger.warning("The checks of the task #{task} are at work already.")
    else
      Check.keep(work, sealed["body"], loop.shared.home, if(full?(at_once), do: @full))
      begin(Check, task, loop)
    end
  end

  defp place(envelope, sealed, at_once, loop) do
    try = Try.new(sealed["body"], envelope, now())

    cond do
      Enum.any?(Session.all(), &(&1.task == envelope.task)) ->
        Logger.warning("The task #{envelope.task} is at work already.")

      full?(at_once) ->
        started(%{try | ended: "failed", why: @full}, nil, loop)

      true ->
        started(try, sealed["token"], loop)
    end
  end

  defp full?(at_once), do: Enum.count(Session.all() ++ Check.all(), &(not &1.ended?)) >= at_once

  defp started(try, token, loop) do
    folder = Session.folder(loop.shared.home, try.envelope.task)
    if is_binary(token), do: Home.write!(Path.join(folder, "token"), token)
    Try.keep(try, folder)
    begin(Session, try.envelope.task, loop)
  end

  ## Orders

  @stopped "It was stopped on the site."

  defp obey(orders, loop), do: Enum.reduce(orders, loop, &obeyed/2)

  defp obeyed(given, loop) do
    with {:ok, order} <- Order.read(given),
         false <- order.id in loop.done do
      carried_out(order, loop)
    else
      true ->
        loop

      :error ->
        Logger.warning("An order of the site is not known here.")
        loop
    end
  end

  defp carried_out(%{order: "push"} = order, loop), do: push(order, loop)

  defp carried_out(order, loop) do
    order(order)
    done(order.id, loop)
  end

  defp done(nil, loop), do: loop
  defp done(id, loop), do: %{loop | done: loop.done ++ [id]}

  defp push(%{id: id, work: %{body: body, signature: signature}}, loop) do
    case open(%{"body" => body, "signature" => signature}, loop) do
      {:ok, %Push.Work{} = work} ->
        if Enum.any?(loop.pushing, fn {_ref, {_id, one}} -> one.task == work.task end),
          do: loop,
          else: pushing(id, work, loop)

      # It was over before this program started again.
      {:error, :used} ->
        done(id, loop)

      refused ->
        Logger.warning("A push was refused: #{refusal(refused)}.")
        loop
    end
  end

  defp refusal({:error, refusal}), do: refusal
  defp refusal({:ok, _other_work}), do: "the order holds other work"

  defp pushing(id, work, loop) do
    %{ref: ref} =
      Task.Supervisor.async_nolink(MishkaRunner.Pushing, Push, :run, [work, loop.shared])

    %{loop | pushing: Map.put(loop.pushing, ref, {id, work})}
  end

  # Its number is used up only now: a push the site heard nothing of may be made again.
  defp over(:again, _push, loop), do: loop

  defp over(:done, {id, work}, loop) do
    ask()
    done(id, used(work, loop))
  end

  # An order with a round is for the checks of that round. One for work that is over here is done.
  defp order(%{order: "stop", round: round} = order) when is_integer(round) do
    if in_work?(order, Check.all(), [:task, :attempt, :round]),
      do: Check.stop(order.task, order.why || @stopped)
  end

  defp order(%{order: "restart", task: nil}),
    do: Enum.each(Session.all(), &Session.restart(&1.task))

  defp order(order),
    do: if(in_work?(order, Session.all(), [:task, :attempt]), do: ordered(order))

  defp ordered(%{order: "stop"} = order), do: Session.stop(order.task, order.why || @stopped)
  defp ordered(%{order: "restart"} = order), do: Session.restart(order.task)

  defp in_work?(order, all, names),
    do: Enum.any?(all, fn one -> Map.take(one, names) == Map.take(order, names) end)

  defp now, do: System.os_time(:second)
end
