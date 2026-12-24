# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Session do
  @moduledoc """
  One try of one task: it makes the copy of the repository, runs the agent's program in its box,
  reads its lines and tells the site. Everything it knows is in the task's folder
  (`MishkaRunner.Try`), so it goes on after a crash of the agent, of itself or of the whole machine.

  | What happens | What it does |
  |---|---|
  | the agent's program dies in the middle | the same conversation goes on, at most three times; one that never began starts anew |
  | `stop/2` | the program and all it started get TERM, then KILL; the try ends as `stopped` |
  | `restart/1` | the program ends and the same conversation goes on |
  | the minutes or the dollars are used up | the try ends as `limit` |
  | the site does not answer | the lines are kept and sent again, each time after a longer wait |

  Folders of a task: `work` (the copy, which stays until it is swept), `config` (the agent's own
  settings and conversations, which a later try of the task goes on with), and the files `token`,
  `input` and `errors`, gone when the try is over.

  A secret this program knows (the machine's key, the task's token, the model's key) is taken out of
  every line before it is kept or sent.
  """

  use GenServer, restart: :transient

  require Logger

  alias MishkaRunner.{Agent, Box, Home, Program, Site, Try, Workspace}

  @most_crashes 3
  @longest_line 16_000_000
  @go_on "You were interrupted. Look at what is done and go on with the task."

  @typedoc """
  What every session of a runner shares: the `home` folder and the `owner` its boxes are found by (a
  hash of that folder), the `pairing`, the options of Req
  (`http`), the seconds between TERM and KILL (`grace`), and the least milliseconds between two
  reports (`report_ms`) and before one that failed is sent again (`retry_ms`).
  """
  @type shared :: %{
          home: String.t(),
          owner: String.t(),
          pairing: MishkaRunner.Pairing.t(),
          http: keyword(),
          grace: number(),
          report_ms: non_neg_integer(),
          retry_ms: non_neg_integer(),
          loop: pid()
        }

  defstruct [
    :shared,
    :folder,
    :try,
    :token,
    :secrets,
    :agent,
    :box,
    :port,
    :making,
    :sending,
    :flush,
    :halt,
    :result,
    :last_turn,
    wait: nil,
    part: "",
    dirty?: false
  ]

  @doc "The folder of `task` in `home`."
  @spec folder(String.t(), String.t()) :: String.t()
  def folder(home, task), do: Path.join([home, "tasks", task])

  @doc "Begins the try kept in the folder of `task` (`MishkaRunner.Try`), or goes on with it."
  @spec start_link({shared(), String.t()}) :: GenServer.on_start()
  def start_link({_shared, task} = arg),
    do: GenServer.start_link(__MODULE__, arg, name: name(task))

  defp name(task), do: {:via, Registry, {MishkaRunner.Sessions, task}}

  @doc "Ends the try of `task`, for the reason `why`."
  @spec stop(String.t(), String.t()) :: :ok
  def stop(task, why), do: GenServer.cast(name(task), {:stop, why})

  @doc "Ends the agent's program and goes on with the same conversation."
  @spec restart(String.t()) :: :ok
  def restart(task), do: GenServer.cast(name(task), :restart)

  @doc "The tries at work: the task of each, its attempt and whether it ended."
  @spec all() :: [%{task: String.t(), attempt: pos_integer(), ended?: boolean()}]
  def all do
    Registry.select(MishkaRunner.Sessions, [{{:"$1", :_, :"$2"}, [], [{{:"$1", :"$2"}}]}])
    |> Enum.map(fn {task, {attempt, ended?}} ->
      %{task: task, attempt: attempt, ended?: ended?}
    end)
  end

  @impl true
  def init({shared, task}) do
    folder = folder(shared.home, task)
    {:ok, try} = Try.read(folder)
    listed(task, try)
    agent = Agent.all()[try.envelope.agent]
    token = token(folder)

    session = %__MODULE__{
      shared: shared,
      folder: folder,
      try: try,
      token: token,
      agent: agent,
      box: Box.known()[try.envelope.box],
      secrets: secrets([shared.pairing.key, token | kept_values(agent)])
    }

    {:ok, session, {:continue, :begin}}
  end

  defp token(folder) do
    case Home.read(Path.join(folder, "token")) do
      {:ok, token} -> token
      _none -> nil
    end
  end

  defp kept_values(nil), do: []
  defp kept_values(agent), do: Enum.map(agent.keeps(), &System.get_env/1)

  defp secrets(values), do: Enum.filter(values, &(is_binary(&1) and byte_size(&1) >= 8))

  defp listed(task, try) do
    value = {try.envelope.attempt, try.ended != nil}
    Registry.update_value(MishkaRunner.Sessions, task, fn _before -> value end)
  end

  @impl true
  def handle_continue(:begin, session), do: {:noreply, begin(session)}

  defp begin(%{try: %{ended: ended}} = session) when is_binary(ended), do: flush(session)
  defp begin(%{agent: nil} = session), do: over(session, "failed", missing("agent"))
  defp begin(%{box: nil} = session), do: over(session, "failed", missing("box"))

  defp begin(%{box: box} = session) do
    cond do
      not box.ready?() ->
        over(session, "failed", missing("box"))

      box.reach() == :nothing ->
        over(session, "failed", no_way_out())

      Try.left(session.try) && not session.agent.counts_money?() ->
        over(session, "failed", no_money())

      true ->
        prepare(session)
    end
  end

  defp prepare(%{try: try} = session) do
    case try.until - now() do
      left when left > 0 ->
        Process.send_after(self(), :time_is_up, left * 1_000)
        making = Task.async(Workspace, :make, [try.envelope, work(session)])
        %{session | making: making.ref}

      _over ->
        over(session, "limit", time_is_up())
    end
  end

  defp missing(what), do: "This machine does not have the #{what} the task asks for."
  defp no_way_out, do: "An agent cannot reach its model from the box of this machine yet."
  defp no_money, do: "This agent does not say what it costs, so it can't keep a limit in dollars."
  defp too_dear, do: "It reached the most it may cost."
  defp time_is_up, do: "Its minutes were used up."

  defp work(%{folder: folder}), do: Path.join(folder, "work")
  defp config(%{folder: folder}), do: Path.join(folder, "config")

  @impl true
  def handle_cast({:stop, why}, session), do: {:noreply, halt(session, {"stopped", why})}
  def handle_cast(:restart, %{port: nil} = session), do: {:noreply, session}
  def handle_cast(:restart, session), do: {:noreply, halt(session, :again)}

  @impl true
  def handle_info(:time_is_up, session),
    do: {:noreply, halt(session, {"limit", time_is_up()})}

  def handle_info({ref, made}, %{making: ref} = session) do
    Process.demonitor(ref, [:flush])
    {:noreply, made(made, %{session | making: nil})}
  end

  def handle_info({ref, answer}, %{sending: {ref, report}} = session) do
    Process.demonitor(ref, [:flush])
    sent(answer, report, %{session | sending: nil})
  end

  def handle_info(:flush, session), do: {:noreply, send_report(%{session | flush: nil})}

  def handle_info({port, {:data, {:noeol, part}}}, %{port: port} = session),
    do: {:noreply, %{session | part: joined(session.part, part)}}

  def handle_info({port, {:data, {:eol, part}}}, %{port: port} = session) do
    line = joined(session.part, part)
    {:noreply, heard(JSON.decode(line), %{session | part: ""})}
  end

  def handle_info({port, {:exit_status, _code}}, %{port: port} = session) do
    session.box.clear(session.shared.owner, try_name(session))
    {:noreply, exited(%{session | port: nil, part: ""})}
  end

  # What an old port or a task that was let go still sends.
  def handle_info(_late, session), do: {:noreply, session}

  # A line that never ends is not kept: it is no event, and memory has an end.
  defp joined(before, part) when byte_size(before) + byte_size(part) > @longest_line, do: ""
  defp joined(before, part), do: before <> part

  ## The agent's program

  defp made(:ok, %{halt: nil} = session), do: launch(session)
  defp made({:error, why}, session), do: over(session, "failed", why)
  defp made(_made_too_late, session), do: exited(session)

  defp launch(%{try: try} = session) do
    inside = session.box.inside(folders(session))

    task = %{
      prompt: if(try.turn > 0, do: @go_on, else: try.envelope.prompt),
      session: try.session,
      resume?: try.known?,
      dollars: Try.left(try),
      hub: try.envelope.hub,
      token: session.token,
      work: inside.work,
      config: inside.config
    }

    run(task, session)
  end

  # Less than a cent buys no answer.
  defp run(%{dollars: dollars}, session) when is_number(dollars) and dollars < 0.01,
    do: over(session, "limit", too_dear())

  defp run(task, %{agent: agent} = session) do
    config = Home.folder!(config(session))
    for {name, text} <- agent.files(task), do: Home.write_text!(Path.join(config, name), text)
    env = agent.env(task)

    port =
      {agent.program(), agent.args(task)}
      |> session.box.wrap(%{
        owner: session.shared.owner,
        work: try_name(session),
        folders: folders(session),
        closed: [],
        env: agent.keeps() ++ Enum.map(env, &elem(&1, 0)),
        door: nil
      })
      |> Program.open(%{
        folder: session.folder,
        at: work(session),
        grace: session.shared.grace,
        input: task.prompt,
        keeps: agent.keeps(),
        env: env
      })

    %{session | port: port, result: nil}
  end

  defp folders(session), do: %{work: work(session), config: config(session)}
  defp try_name(session), do: "try-#{session.try.envelope.task}"

  defp heard({:ok, %{} = line}, session) do
    line
    |> session.agent.read()
    |> Enum.reduce(session, &event/2)
    |> keep()
    |> flush()
  end

  defp heard(_not_json, session), do: session

  defp event({:session_started, id}, session),
    do: put_try(session, %{session.try | session: id, known?: true})

  defp event({:turn_started, id}, %{last_turn: id} = session), do: session

  defp event({:turn_started, id}, session),
    do:
      put_try(%{session | last_turn: id, result: nil}, %{session.try | turn: session.try.turn + 1})

  defp event({:output_text_final, text}, session), do: say(session, text)
  defp event({:tool_call, text}, session), do: say(session, String.slice(text, 0, 300))

  defp event({:usage, dollars}, session),
    do: put_try(session, %{session.try | cost: max(session.try.cost || 0, dollars)})

  # Its own program has no limit, so this one ends it after the turn that went over.
  defp event({:turn_cost, dollars}, session) do
    session = put_try(session, %{session.try | cost: (session.try.cost || 0) + dollars})
    if Try.left(session.try) == 0, do: halt(session, {"limit", too_dear()}), else: session
  end

  defp event(ended, session), do: %{session | result: ended}

  defp say(session, text, tag \\ "turn"),
    do: put_try(session, Try.say(session.try, hidden(text, session.secrets), tag))

  defp hidden(text, []), do: text
  defp hidden(text, secrets), do: String.replace(text, secrets, "[hidden]")

  defp put_try(session, try), do: %{session | try: try, dirty?: true}

  defp keep(session), do: %{session | try: Try.keep(session.try, session.folder)}

  ## How it ends

  # What it is ended for is kept until its program is gone; the first reason counts, but a stop or a
  # limit is stronger than a restart.
  defp halt(%{try: %{ended: ended}} = session, _why) when is_binary(ended), do: session
  defp halt(%{halt: {_ending, _why}} = session, _later), do: session

  defp halt(%{port: nil, making: nil} = session, why), do: exited(%{session | halt: why})
  defp halt(%{port: nil} = session, why), do: %{session | halt: why}

  defp halt(session, why) do
    if session.halt == nil, do: Program.stop(session.port)
    %{session | halt: why}
  end

  # A program that was done before the stop reached it is done.
  defp exited(%{result: {:run_completed, _text}} = session), do: over(session, "done", nil)
  defp exited(%{halt: {ended, why}} = session), do: over(session, ended, why)
  defp exited(%{halt: :again} = session), do: launch(%{session | halt: nil})
  defp exited(%{result: {:run_limited, why}} = session), do: over(session, "limit", why)
  defp exited(%{result: {:run_failed, why}} = session), do: over(session, "failed", why)
  defp exited(session), do: crashed(session, session.try.crashes + 1)

  defp crashed(session, crashes) when crashes > @most_crashes,
    do: over(session, "failed", "The agent stopped #{crashes} times. #{last_error(session)}")

  defp crashed(%{try: try} = session, crashes) do
    try = if try.known?, do: try, else: Try.afresh(try)
    session |> put_try(%{try | crashes: crashes}) |> keep() |> launch()
  end

  defp last_error(session) do
    case Program.last_error(session.folder) do
      nil -> ""
      said -> "It said last: #{said}"
    end
  end

  defp over(session, ended, why) do
    why = why && why |> hidden(session.secrets) |> String.trim() |> String.slice(0, 500)
    session = committed(session)
    session = session |> put_try(%{session.try | ended: ended, why: why}) |> keep()
    listed(session.try.envelope.task, session.try)
    for name <- ["token", "input", "errors"], do: File.rm(Path.join(session.folder, name))
    if session.agent, do: forget_files(session)
    flush(session)
  end

  defp committed(session) do
    case Workspace.commits(work(session), session.try.envelope.base) do
      0 -> session
      1 -> say(session, "1 commit on #{session.try.envelope.branch}", "git")
      many -> say(session, "#{many} commits on #{session.try.envelope.branch}", "git")
    end
  end

  # The files the agent was started with hold the task's token.
  defp forget_files(session) do
    task = %{token: nil, hub: "", work: "", config: config(session)}
    for {name, _text} <- session.agent.files(task), do: File.rm(Path.join(task.config, name))
  end

  ## What the site is told

  defp flush(%{dirty?: false, try: %{ended: nil}} = session), do: session
  defp flush(%{sending: nil, flush: nil, wait: nil} = session), do: send_report(session)
  defp flush(%{sending: nil, flush: nil} = session), do: later(session, session.wait)
  defp flush(session), do: session

  defp later(session, ms), do: %{session | flush: Process.send_after(self(), :flush, ms)}

  defp send_report(%{shared: shared} = session) do
    report = Try.report(session.try)
    sending = Task.async(Site, :report, [shared.pairing, report, shared.http])
    %{session | sending: {sending.ref, report}, dirty?: false}
  end

  defp sent({:ok, answer}, report, session) do
    with [_ | _] = orders <- answer["orders"], do: send(session.shared.loop, {:orders, orders})

    session =
      keep(%{session | try: Try.taken(session.try, report), wait: session.shared.report_ms})

    cond do
      report["ended"] -> {:stop, :normal, finished(session)}
      session.try.unsent != [] -> {:noreply, later(session, 0)}
      true -> {:noreply, flush(session)}
    end
  end

  defp sent({:error, :unpaired}, _report, session) do
    send(session.shared.loop, :unpaired)
    {:noreply, session}
  end

  defp sent({:error, why}, _report, session) do
    Logger.warning("A report of the task #{session.try.envelope.task} was not taken. #{why}")
    wait = Site.longer(session.wait, session.shared.retry_ms)
    {:noreply, later(%{session | wait: wait, dirty?: true}, wait)}
  end

  defp finished(session) do
    keep(%{session | try: %{session.try | finished: now()}})
  end

  defp now, do: System.os_time(:second)
end
