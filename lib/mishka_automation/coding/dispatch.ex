# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Dispatch do
  @moduledoc """
  The tasks a runner does (#24, ADR 0077): what `todo/2` answers a poll of its door with, beside the
  rounds of checks (`MishkaAutomation.Coding.Checks.Runner`).

  A machine gets a task when it is ready for one (`MishkaAutomation.Coding.Dispatch.Ready`), has a
  free place, and the task fits it as it fits any other machine (`MishkaAutomation.Coding.Tasks`).
  The site claims it for the machine, so one machine has it, and sends signed work
  (`MishkaAutomation.Coding.Envelope`) with the token its agent's tools take
  (`MishkaAutomation.Coding.Dispatch.Token`).

  A task goes out again, each time as a new `attempt`, while the machine holds it and nothing works
  on it: its checks said no or a person answered after its agent had ended, or the work was lost on
  its way. Where the conversation is known the same one goes on. After 3 times in a row
  with nothing in between the task has failed.

  Every task has a limit in dollars, its own or the site's (`MishkaAutomation.Coding.settings/1`), over
  all its attempts. What is left goes out with the prices of the model; without a price no work goes.

  A poll that names the session of a task counts as a call of its agent, so a long turn is no
  silence. A session of a task the machine has no more is stopped by an order. When a person presses "Restart the
  runner", one order starts its agents again, and goes out until the runner says that it did.
  The branch of approved work is pushed by an order too (`MishkaAutomation.Coding.Dispatch.Pushes`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.{Coding, CodingMachine, CodingTask}
  alias MishkaAutomation.Coding.{Checks, Envelope, Order, Repositories, Tasks, Workspace}
  alias MishkaAutomation.Coding.Dispatch.{Prompt, Pushes, Ready, Token, Tried}
  alias MishkaAutomation.Coding.Machines.{Code, Hello}

  @most_starts 3
  @grace_seconds 150
  @start_seconds 120
  @minutes 120
  @working [:claimed, :planning, :writing]

  @doc "The minutes one attempt has."
  @spec minutes() :: pos_integer()
  def minutes, do: @minutes

  @doc """
  What `machine` starts and stops now, for what it says it does: checks first, then tasks. One query for the
  tasks it has, one for a free place, and more only for a task that starts.
  """
  @spec todo(CodingMachine.t(), Hello.t()) :: Checks.Runner.todo()
  def todo(%{kind: :mcp}, _hello), do: %{work: [], orders: []}

  def todo(machine, hello) do
    checks = Checks.Runner.todo(machine, hello)
    tasks = tasks(machine, hello)
    for %{} = task <- Enum.map(hello.sessions, &held(tasks, &1, machine)), do: Tasks.heard(task)

    free =
      machine.at_once - length(hello.sessions) - length(hello.checks) - length(checks.work)

    %{
      work: checks.work ++ work(machine, hello, tasks, max(free, 0)),
      orders:
        checks.orders ++
          stops(machine, hello, tasks) ++
          restart(machine, hello) ++ Pushes.orders(machine, hello, tasks)
    }
  end

  defp tasks(machine, hello) do
    said = Enum.map(hello.sessions, & &1.task)

    CodingTask
    |> Ash.Query.filter(
      (machine_id == ^machine.id and state in ^[:opening | @working]) or id in ^said
    )
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(tenant: machine.site_id, authorize?: false)
  end

  defp held(tasks, session, machine) do
    Enum.find(tasks, fn task ->
      task.id == session.task and task.attempt == session.attempt and
        task.machine_id == machine.id and task.state in CodingTask.held()
    end)
  end

  ## Orders

  defp stops(machine, hello, tasks) do
    for session <- hello.sessions, not goes_on?(tasks, session, machine) do
      stop(session, Enum.find(tasks, &(&1.id == session.task)))
    end
  end

  # An agent whose task is done ends by itself in a moment.
  defp goes_on?(tasks, session, machine) do
    Enum.any?(tasks, fn task ->
      task.id == session.task and task.attempt == session.attempt and
        task.machine_id == machine.id and task.state in [:done | CodingTask.held()]
    end)
  end

  # Its runner names an order it carried out only while the order comes, so the site keeps that it did.
  defp restart(%{restart_at: nil}, _hello), do: []

  defp restart(%{restart_at: at} = machine, hello) do
    id = "restart-#{DateTime.to_unix(at, :microsecond)}"

    if id in hello.done do
      restarted(machine)
      []
    else
      {:ok, order} = Order.builder(%{id: id, order: "restart"})
      [Order.sent(order)]
    end
  end

  # Pressed again in between, it starts them again.
  defp restarted(%{restart_at: at} = machine) do
    machine
    |> Ash.Changeset.for_update(:restarted, %{}, tenant: machine.site_id, authorize?: false)
    |> Ash.Changeset.filter(expr(restart_at == ^at))
    |> Ash.update()
  end

  @doc "Ends the `attempt` of a `session` with an order, as an answer holds it. `task`, as it is now or nil, gives the reason."
  @spec stop(%{task: String.t(), attempt: pos_integer()}, CodingTask.t() | nil) :: map()
  def stop(%{task: id, attempt: attempt}, task) do
    {:ok, order} =
      Order.builder(%{
        id: "stop-#{id}-#{attempt}",
        order: "stop",
        task: id,
        attempt: attempt,
        why: why(task)
      })

    Order.sent(order)
  end

  defp why(%{state: state, stopped_why: why})
       when state in [:stopped, :failed] and is_binary(why),
       do: why

  defp why(_another), do: gettext("The site does not wait for this work any more.")

  ## Work

  defp work(_machine, _hello, _tasks, 0), do: []

  defp work(machine, hello, tasks, free) do
    with {:ok, ready} <- Ready.of(machine),
         {mine, left} = mine(machine, hello, tasks, free),
         new? = left > 0 and Tasks.waiting?(machine, ready),
         true <- mine != [] or new?,
         {:ok, _client} <- Ready.client(machine) do
      new = if new?, do: claimed(machine, ready, left), else: []
      Enum.flat_map(mine ++ new, &sent(&1, machine, ready))
    else
      _nothing_or_not_ready -> []
    end
  end

  defp mine(machine, hello, tasks, free) do
    running = Enum.map(hello.sessions, & &1.task)

    mine =
      tasks
      |> Enum.filter(&(&1.machine_id == machine.id and &1.id not in running and idle?(&1)))
      |> Enum.take(free)

    {mine, free - length(mine)}
  end

  # Held, and nothing works on it: never sent, ended there, or lost on its way.
  defp idle?(%{state: state} = task) when state in @working do
    tried = Tried.of(task)

    not Tried.this?(tried, task) or tried.over or
      System.os_time(:second) - tried.sent > @grace_seconds
  end

  defp idle?(_waits_or_over), do: false

  defp claimed(machine, ready, free) do
    fn -> Tasks.claim(machine, nil, ready) end
    |> Stream.repeatedly()
    |> Stream.take_while(&match?({:ok, _task}, &1))
    |> Enum.take(free)
    |> Enum.map(&elem(&1, 1))
  end

  defp sent(task, machine, ready) do
    tried = Tried.next(task, machine, ready.model)

    with {:ok, dollars} <- left(task, tried),
         {:ok, box} <- box(task, machine, ready),
         {:ok, task, place} <- place(task),
         {:ok, envelope} <-
           envelope(task, tried, %{
             machine: machine,
             ready: ready,
             box: box,
             place: place,
             dollars: dollars
           }) do
      out(task, tried, envelope, machine)
    else
      {:failed, why} -> nothing(Tasks.fail(task, why))
      {:error, why} -> nothing(Tasks.give_back(task, why))
    end
  end

  defp nothing(_written), do: []

  # Two polls at one moment: the first one sends it.
  defp out(task, tried, envelope, machine) do
    given = %{attempt: tried.attempt, tried: Tried.kept(tried)}

    case Tasks.act(task, :sent, Map.put(given, :before, task.attempt)) do
      {:ok, task} ->
        {_public, private} = Code.signing_pair(machine.key_hash)
        [envelope |> Envelope.seal(private) |> Map.put(:token, Token.new(machine, task))]

      {:error, _sent_or_moved} ->
        []
    end
  end

  # What a task may cost is for all its attempts, and what one of them did not tell counts as told last.
  defp left(%{starts: starts}, _tried) when starts >= @most_starts do
    {:failed,
     gettext("Its agent was started {$times} times and did not finish.", times: @most_starts)}
  end

  defp left(task, tried) do
    left = Ready.limit(task) - tried.dollars

    if left > 0,
      do: {:ok, Float.floor(left, 4)},
      else: {:failed, gettext("It reached the most it may cost.")}
  end

  # As with its checks: work of somebody nobody vouches for runs only in a strict sandbox, but on the
  # machine a person gave it to by name.
  defp box(task, machine, ready) do
    wanted =
      if task.outside and task.vouched_machine_id != machine.id,
        do: ready.strict,
        else: [Coding.settings(task.site_id).box]

    case Enum.find(wanted, &(&1 in ready.boxes)) do
      nil -> {:error, gettext("The machine has no sandbox of the kind this task needs.")}
      box -> {:ok, box}
    end
  end

  defp place(%{repository: nil} = task), do: {:ok, task, %{}}

  defp place(task) do
    with {:ok, task, place} <- Repositories.place(task),
         nil <- Checks.unready(task) do
      {:ok, task, %{repository: place.url, base: task.base, branch: task.branch}}
    end
  end

  defp envelope(task, tried, %{machine: machine, ready: ready} = given) do
    session = task.session

    given.place
    |> Map.merge(%{
      machine: machine.id,
      task: task.id,
      attempt: tried.attempt,
      kind: if(session, do: "resume", else: "start"),
      session: session,
      agent: machine.agent,
      box: given.box,
      model: ready.model.name,
      prices: [ready.model.price],
      prompt: Prompt.text(task),
      minutes: @minutes,
      dollars: given.dollars,
      hosts: hosts(task),
      hub: ready.hub,
      number: 16 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower),
      ends: System.os_time(:second) + @start_seconds
    })
    |> Envelope.builder()
    |> case do
      {:ok, envelope} -> {:ok, envelope}
      {:error, _shape} -> {:error, gettext("The site could not write down this work.")}
    end
  end

  # Its commits go to an address of the site itself.
  defp hosts(%{repository: nil, site_id: site_id}), do: Workspace.hosts(site_id)

  defp hosts(%{site_id: site_id}) do
    case URI.parse(Ready.origin(site_id)) do
      %{scheme: "https", host: host} -> Enum.uniq([host | Workspace.hosts(site_id)])
      _this_computer -> Workspace.hosts(site_id)
    end
  end
end
