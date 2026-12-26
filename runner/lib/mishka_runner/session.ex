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
  | the agent's program ends well and handed the task in | the try is `done` |
  | it ends well without that | the same conversation is told to hand in, once; then the try is `failed` |
  | the agent's program dies in the middle | the same conversation goes on, at most three times; one that never began starts anew |
  | `stop/2` | the program and all it started get TERM, then KILL; the try ends as `stopped` |
  | `restart/1` | the program ends and the same conversation goes on |
  | the minutes, the dollars or the room on the disk are used up | the try ends as `limit` |
  | the site does not answer | the lines are kept and sent again, each time after a longer wait |

  The agent gets no key and no token. Its model and the site's tools are behind the door of the try
  (`MishkaRunner.Door`), which counts what the model costs and keeps the limit in dollars. Without such a
  limit, or without a token to hand in with, no agent starts.

  Folders of a task: `work` (the copy, which stays until it is swept), `config` (the agent's own
  settings and conversations, of which a later start keeps the conversations), `door` with its socket, what
  each attempt used in `sums-<attempt>`, and the files `token`, `input` and `errors`, gone when the try is over.

  The agent may only read the settings it was started with, and what it wrote beside them is gone at its next
  start, but for its conversations.

  **A site that is away** is waited for. An agent that ended without handing in, or found no tools of the site,
  is judged only when the site took a report. If one was not taken since the agent began, it goes on where it
  was and nothing is held against it. The minutes of the task go on.

  A secret this program knows (the machine's key, the task's token, the model's key) is taken out of
  every line before it is kept or sent, though the agent should never have seen one.
  """

  use GenServer, restart: :transient

  require Logger

  alias MishkaRunner.{Agent, Agent.Setting, Box, Door, Home, Program, Site, Try, Workspace}

  @most_crashes 3
  @longest_line 16_000_000
  @go_on "You were interrupted. Look at what is done and go on with the task."
  @hand_in "You ended without handing in. If the work is done, hand it in with tasks.submit. If you cannot do it, call tasks.release and say why."

  @typedoc """
  What every session of a runner shares: the `home` folder and the `owner` its boxes are found by (a
  hash of that folder), the `pairing`, the options of Req (`http`), how a name is looked up (`find`), the
  seconds between TERM and KILL (`grace`), and the least milliseconds between two reports (`report_ms`) and
  before one that failed is sent again (`retry_ms`).
  """
  @type shared :: %{
          home: String.t(),
          owner: String.t(),
          pairing: MishkaRunner.Pairing.t(),
          http: keyword(),
          find: (String.t() -> Door.found()),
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
    :setting,
    :box,
    :door,
    :port,
    :making,
    :sending,
    :flush,
    :halt,
    :result,
    :last_turn,
    :code,
    wait: nil,
    away?: false,
    asks_site?: false,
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
    setting = agent && Setting.read(agent)
    token = token(folder)

    session = %__MODULE__{
      shared: shared,
      folder: folder,
      try: try,
      token: token,
      agent: agent,
      setting: setting,
      box: Box.known()[try.envelope.box],
      secrets: secrets([shared.pairing.key, token, setting && Setting.secret(setting)])
    }

    {:ok, session, {:continue, :begin}}
  end

  defp token(folder) do
    case Home.read(Path.join(folder, "token")) do
      {:ok, token} -> token
      _none -> nil
    end
  end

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

      session.token == nil ->
        over(session, "failed", no_token())

      why = too_old(session) ->
        over(session, "failed", why)

      why = Setting.missing(session.setting, model(session)) || no_price(session) ->
        over(session, "failed", why)

      true ->
        open(session)
    end
  end

  defp too_old(%{agent: agent, box: box}) do
    version = Agent.found([box])[agent.key()]
    least = agent.least_version()

    cond do
      version == nil ->
        "The box of this machine has no #{agent.program()}."

      Version.compare(version, least) == :lt ->
        "The box has #{agent.program()} #{version}, and #{least} is the oldest that works here."

      true ->
        nil
    end
  end

  # What the site names is what it has a price for.
  defp model(%{try: %{envelope: envelope}, setting: setting}), do: envelope.model || setting.model

  defp no_price(%{try: %{envelope: envelope}} = session) do
    priced = for price <- envelope.prices || [], do: price.model

    cond do
      envelope.dollars == nil ->
        "The site named no limit in dollars, and this machine starts no agent without one."

      model(session) not in priced ->
        "No price is known for #{model(session)}, so its limit in dollars could not be kept."

      true ->
        nil
    end
  end

  # The hub is on nobody's list: it is signed, and has an address of its own at the door.
  defp open(%{try: %{envelope: envelope}, shared: shared, token: token} = session) do
    models = [model(session) | envelope.models || []]

    opened =
      Door.start_link(
        folder: session |> door_folder() |> Home.folder!(),
        hosts: envelope.hosts,
        find: shared.find,
        http: shared.http,
        model: Setting.door(session.setting, models),
        hub: %{address: envelope.hub, token: fn -> token end},
        prices: envelope.prices || [],
        dollars: envelope.dollars,
        keep: Path.join(session.folder, "sums-#{envelope.attempt}"),
        tell: self()
      )

    case opened do
      {:ok, door} -> prepare(%{session | door: door})
      :ignore -> over(session, "failed", no_door())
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
  defp no_way_out, do: "An agent cannot reach its model from the box of this machine."
  defp no_door, do: "The way out of the box could not be made on this machine."
  defp no_token, do: "The site gave no key for its tools, so nothing could be handed in."
  defp no_hand_in, do: "It ended without handing in."
  defp too_dear, do: "It reached the most it may cost."
  defp time_is_up, do: "Its minutes were used up."
  defp too_much, do: "It wrote more than this machine keeps for one task."

  defp work(%{folder: folder}), do: Path.join(folder, "work")
  defp config(%{folder: folder}), do: Path.join(folder, "config")
  defp door_folder(%{folder: folder}), do: Path.join(folder, "door")

  @impl true
  def handle_cast({:stop, why}, session), do: {:noreply, halt(session, {"stopped", why})}
  def handle_cast(:restart, %{port: nil} = session), do: {:noreply, session}
  def handle_cast(:restart, session), do: {:noreply, halt(session, :again)}

  @impl true
  def handle_info(:time_is_up, session),
    do: {:noreply, halt(session, {"limit", time_is_up()})}

  def handle_info({door, :handed_in}, %{door: door} = session),
    do: {:noreply, session |> put_try(%{session.try | handed_in?: true}) |> keep()}

  def handle_info({door, :over}, %{door: door} = session),
    do: {:noreply, halt(session, {"limit", too_dear()})}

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

  def handle_info({port, {:exit_status, code}}, %{port: port} = session) do
    session.box.clear(session.shared.owner, try_name(session))
    {:noreply, session |> full() |> Map.merge(%{port: nil, part: "", code: code}) |> exited()}
  end

  # What an old port or a task that was let go still sends.
  def handle_info(_late, session), do: {:noreply, session}

  # A line that never ends is not kept: it is no event, and memory has an end.
  defp joined(before, part) when byte_size(before) + byte_size(part) > @longest_line, do: ""
  defp joined(before, part), do: before <> part

  defp full(%{halt: {_ending, _why}} = session), do: session

  defp full(session),
    do:
      if(Program.full?(session.folder),
        do: %{session | halt: {"limit", too_much()}},
        else: session
      )

  ## The agent's program

  defp made(:ok, %{halt: nil} = session), do: launch(session)
  defp made({:error, why}, session), do: over(session, "failed", why)
  defp made(_made_too_late, session), do: exited(session)

  defp launch(%{try: try} = session) do
    inside = session.box.inside(folders(session))

    task = %{
      prompt: prompt(try),
      session: try.session,
      resume?: try.known?,
      model: session.agent.asks(model(session)),
      wire: session.setting.wire.key(),
      door: Door.address(),
      hub?: true,
      work: inside.work,
      config: inside.config
    }

    run(task, session)
  end

  # A conversation that is new was told nothing yet.
  defp prompt(%{known?: false} = try), do: try.envelope.prompt
  defp prompt(%{asked?: true}), do: @hand_in
  defp prompt(%{turn: turn}) when turn > 0, do: @go_on
  defp prompt(try), do: try.envelope.prompt

  defp run(task, %{agent: agent} = session) do
    config = Home.folder!(config(session))

    # What the agent wrote there itself could change what it may do.
    for name <- File.ls!(config) -- agent.keeps_between_tries(),
        do: File.rm_rf!(Path.join(config, name))

    for {name, text} <- agent.files(task), do: Home.write_text!(Path.join(config, name), text)
    env = agent.env(task)

    port =
      {agent.program(), agent.args(task)}
      |> session.box.wrap(%{
        owner: session.shared.owner,
        work: try_name(session),
        folders: folders(session),
        closed: for({name, _text} <- agent.files(task), do: {:config, name}),
        env: env,
        door: door_folder(session)
      })
      |> Program.open(%{
        folder: session.folder,
        grace: session.shared.grace,
        input: agent.prompt(task.prompt),
        keeps: [],
        env: env
      })

    %{session | port: port, result: nil, code: nil, away?: false}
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

  defp event({:turn_cost, dollars}, session),
    do: put_try(session, %{session.try | cost: (session.try.cost || 0) + dollars})

  defp event({:run_refused, why}, session), do: halt(session, {"failed", why})
  defp event({:hub_lost, _why} = lost, session), do: halt(%{session | result: lost}, :alone)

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
  defp exited(%{code: 0, halt: halt} = session) do
    case {handed_in?(session), halt} do
      {true, _any} -> over(session, "done", nil)
      {false, nil} -> ask_site(session)
      {false, _why} -> halted(session)
    end
  end

  defp exited(%{halt: nil, result: result} = session) do
    case result do
      {:run_limited, why} -> over(session, "limit", why)
      {:run_failed, why} -> over(session, "failed", why)
      {:session_gone, _why} -> session |> put_try(Try.afresh(session.try)) |> crashed()
      _nothing_said when session.away? -> ask_site(session)
      _nothing_said -> crashed(session)
    end
  end

  defp exited(session), do: halted(session)

  defp halted(%{halt: :again} = session), do: launch(%{session | halt: nil})
  defp halted(%{halt: :alone} = session), do: ask_site(%{session | halt: nil})
  defp halted(%{halt: {ended, why}} = session), do: over(session, ended, why)

  # A report that is taken says that the site is there; one is asked for at once.
  defp ask_site(session) do
    session = %{session | asks_site?: true, dirty?: true}

    if session.sending,
      do: session,
      else: send_report(%{session | flush: session.flush && not_now(session.flush)})
  end

  defp not_now(timer) do
    Process.cancel_timer(timer)
    nil
  end

  defp site_there(%{asks_site?: false} = session), do: session
  defp site_there(session), do: go_on(%{session | asks_site?: false})

  defp go_on(%{away?: true} = session), do: launch(session)
  defp go_on(%{result: {:hub_lost, _why}} = session), do: crashed(session)
  defp go_on(session), do: hand_in(session)

  defp handed_in?(session), do: session.try.handed_in? or Door.handed_in?(session.door)

  defp hand_in(%{try: %{asked?: true}} = session), do: over(session, "failed", no_hand_in())

  defp hand_in(session),
    do: session |> put_try(%{session.try | asked?: true}) |> keep() |> launch()

  defp crashed(session), do: crashed(session, session.try.crashes + 1)

  defp crashed(%{result: {:hub_lost, why}} = session, crashes) when crashes > @most_crashes,
    do: over(session, "failed", why)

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
    session = %{session | asks_site?: false} |> committed() |> counted()
    session = session |> put_try(%{session.try | ended: ended, why: why}) |> keep()
    listed(session.try.envelope.task, session.try)
    for name <- ["token", "input", "errors", "full"], do: File.rm(Path.join(session.folder, name))
    flush(session)
  end

  defp counted(%{door: nil} = session), do: session
  defp counted(session), do: %{session | try: Try.counted(session.try, Door.said(session.door))}

  defp committed(session) do
    case Workspace.commits(work(session), session.try.envelope.base) do
      0 -> session
      1 -> say(session, "1 commit on #{session.try.envelope.branch}", "git")
      many -> say(session, "#{many} commits on #{session.try.envelope.branch}", "git")
    end
  end

  ## What the site is told

  defp flush(%{dirty?: false, try: %{ended: nil}} = session), do: session
  defp flush(%{sending: nil, flush: nil, wait: nil} = session), do: send_report(session)
  defp flush(%{sending: nil, flush: nil} = session), do: later(session, session.wait)
  defp flush(session), do: session

  defp later(session, ms), do: %{session | flush: Process.send_after(self(), :flush, ms)}

  defp send_report(%{shared: shared} = session) do
    session = counted(session)
    report = Try.report(session.try)
    sending = Task.async(Site, :report, [shared.pairing, report, shared.http])
    %{session | sending: {sending.ref, report}, dirty?: false}
  end

  defp sent({:ok, answer}, report, session) do
    with [_ | _] = orders <- answer["orders"], do: send(session.shared.loop, {:orders, orders})

    session =
      keep(%{session | try: Try.taken(session.try, report), wait: session.shared.report_ms})

    if report["ended"],
      do: {:stop, :normal, finished(session)},
      else: {:noreply, session |> next_report() |> site_there()}
  end

  defp sent({:error, :unpaired}, _report, session) do
    send(session.shared.loop, :unpaired)
    {:noreply, session}
  end

  defp sent({:error, why}, _report, session) do
    Logger.warning("A report of the task #{session.try.envelope.task} was not taken. #{why}")
    wait = Site.longer(session.wait, session.shared.retry_ms)
    {:noreply, later(%{session | wait: wait, dirty?: true, away?: true}, wait)}
  end

  defp next_report(%{try: %{unsent: []}} = session), do: flush(session)
  defp next_report(session), do: later(session, 0)

  defp finished(session) do
    keep(%{session | try: %{session.try | finished: now()}})
  end

  defp now, do: System.os_time(:second)
end
