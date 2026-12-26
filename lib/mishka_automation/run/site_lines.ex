# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.SiteLines do
  @moduledoc """
  The lines of the Control room's log (`MishkaAutomation.Run.Log`) that something beside a run's own
  steps writes: a connection, a level, a budget, a chat or a coding agent. Most belong to no run, and the
  log says "no run" where a run's line names its trace.

  | Kind | When | Written by |
  |---|---|---|
  | `connection_refused` | the other side refused a connection's secret | a call kept (`MishkaAutomation.ConnectionCall :record`) |
  | `connection_failed` | a connection gave no good answer | the same |
  | `connection_slow` | it answered after `slow_ms/0` or later | the same |
  | `level_dropped` | a workflow lost a level by itself | the ledger (`MishkaAutomation.LevelChange :record`) |
  | `budget_held`, `budget_near` | a budget is spent, or at its warning line | `MishkaAutomation.Spend.Told.tell/2` |
  | `channel_refused`, `channel_uncertain` | a chat did not take a message, or nobody knows whether it did | the end of a message (`MishkaAutomation.Channels.Outbox`) |
  | `channel_failing` | a chat refuses the secret of an account, which is held | the same |
  | `agent_session`, `agent_failed`, `agent_stopped` | a coding agent's work is over | a task that ends (`MishkaAutomation.CodingTask`) |

  A call of a run and a session of a run's step are lines of that run. A run's calls through one
  connection say the same thing once for each step, and calls of no run once a minute, so a
  connection in a loop can't fill the log. A room of a chat says so once a minute too.

  Slow is two seconds. Another number:

      config :mishka_automation, MishkaAutomation.Run.SiteLines, slow_ms: 5_000
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Channels.Rooms
  alias MishkaAutomation.{Connection, ConnectionCall, LevelChange, Plugins, StepRun}
  alias MishkaAutomation.Engine.{Journal, Lines}
  alias MishkaAutomation.Spend.Words
  alias MishkaCmsCore.Runtime.States.RateLimitState

  @minute 60_000

  @doc "How long a tool or a connection may take before its line says that it was slow."
  @spec slow_ms() :: pos_integer()
  def slow_ms,
    do: :mishka_automation |> Application.get_env(__MODULE__, []) |> Keyword.get(:slow_ms, 2_000)

  @doc """
  The line of a connection's call that was refused, failed or was slow. Nothing, and no query, for
  one that went well; else one read of the connection's name.
  """
  @spec connection(ConnectionCall.t()) :: :ok
  def connection(call) do
    case connection_kind(call) do
      nil -> :ok
      kind -> if first?(kind, call), do: connection_line(kind, call), else: :ok
    end
  end

  defp connection_kind(%{outcome: :refused}), do: "connection_refused"
  defp connection_kind(%{outcome: :failed}), do: "connection_failed"

  defp connection_kind(%{ms: ms}) when is_integer(ms),
    do: if(ms >= slow_ms(), do: "connection_slow")

  defp connection_kind(_call), do: nil

  # A run's line has a key, so the journal keeps it once.
  defp first?(_kind, %{run_id: run_id}) when is_binary(run_id), do: true

  defp first?(kind, %{connection_id: id}),
    do: match?({:allow, _count}, RateLimitState.hit("automation_log:#{kind}:#{id}", @minute, 1))

  defp connection_line(kind, call) do
    name = connection_name(call)

    write(call, kind,
      message: connection_said(kind, name, call),
      key: call.run_id && Enum.join([kind, call.connection_id, call.step_id], ":"),
      about: %{workflow_id: call.workflow_id},
      meta: %{
        "connection_id" => call.connection_id,
        "connection" => name,
        "status" => call.status,
        "ms" => call.ms,
        "step_id" => call.step_id
      }
    )
  end

  defp connection_name(%{connection_id: id, site_id: site_id}) do
    Connection
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:name])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> then(&if(&1, do: &1.name, else: gettext("A connection")))
  end

  defp connection_said("connection_refused", name, %{status: status}) when is_integer(status),
    do:
      plain("default", gettext_noop("{$connection} answered {$status}: it refused the secret"),
        connection: name,
        status: to_string(status)
      )

  defp connection_said("connection_refused", name, _call),
    do: plain("default", gettext_noop("{$connection} was refused"), connection: name)

  defp connection_said("connection_slow", name, %{ms: ms}),
    do:
      plain("default", gettext_noop("{$connection} was slow: it answered after {$seconds} s"),
        connection: name,
        seconds: seconds(ms)
      )

  defp connection_said("connection_failed", name, %{message: message})
       when is_binary(message) and message != "",
       do:
         plain("default", gettext_noop("{$connection} gave no good answer: {$why}"),
           connection: name,
           why: Lines.received_text(message)
         )

  defp connection_said("connection_failed", name, _call),
    do: plain("default", gettext_noop("{$connection} gave no good answer"), connection: name)

  @doc "`ms` in seconds with one decimal: \"1.4\"."
  @spec seconds(non_neg_integer()) :: String.t()
  def seconds(ms), do: :erlang.float_to_binary(ms / 1000, decimals: 1)

  @doc "The line of a level a workflow lost by itself; nothing for any other entry of the ledger."
  @spec level(LevelChange.t()) :: :ok
  def level(%{kind: :dropped, by_id: nil} = change) do
    moved =
      plain("default", gettext_noop("\"{$workflow}\" went from level {$from} to level {$to}."),
        workflow: change.workflow_name,
        from: change.from,
        to: change.level
      )

    write(change, "level_dropped",
      message: String.trim("#{moved} #{change.reason}"),
      about: %{workflow_id: change.workflow_id},
      meta: %{"from" => change.from, "to" => change.level}
    )
  end

  def level(_change), do: :ok

  @doc """
  The line of `budget`, its `name`, `workflow` and `project` loaded, that is `:held` or `:near` its line.
  One whose workflow or project is gone has a line about neither.
  """
  @spec budget(:held | :near, map()) :: :ok
  def budget(moment, %{budget: budget, site_id: site_id, spent: spent, share: share}) do
    write(%{site_id: site_id}, "budget_#{moment}",
      message: budget_said(moment, budget, spent, share),
      about: budget_about(budget),
      meta: %{"budget_id" => budget.id, "scope" => budget.scope, "share" => share}
    )
  end

  defp budget_said(:held, budget, spent, _share),
    do:
      plain("default", gettext_noop("The budget of {$name} is held: {$spent} of {$cap} is spent"),
        name: budget_name(budget),
        spent: Words.cost(spent, 0),
        cap: Words.cost(budget.cap, 0)
      )

  defp budget_said(:near, budget, _spent, share),
    do:
      plain("default", gettext_noop("The budget of {$name} is at {$share} % of its limit"),
        name: budget_name(budget),
        share: share
      )

  # A person's budget goes by their address, which is not everyone's to read.
  defp budget_name(%{scope: :person}), do: gettext("one person")
  defp budget_name(%{name: name}) when is_binary(name) and name != "", do: "\"#{name}\""
  defp budget_name(%{scope: :workflow}), do: gettext("a workflow that is gone")
  defp budget_name(%{scope: :project}), do: gettext("a project that is gone")
  defp budget_name(%{scope: :team}), do: gettext("a team that is gone")
  defp budget_name(_site), do: gettext("the site")

  defp budget_about(%{scope: :workflow, workflow: %{id: id}}), do: %{workflow_id: id}
  defp budget_about(%{scope: :project, project: %{id: id}}), do: %{project_id: id}
  defp budget_about(_wider), do: %{}

  @doc """
  The line of a coding `task` that is over: a line of its run when a workflow's step asked for it
  (one read finds the step's run), else of its project. Nothing for a task no agent took.
  """
  @spec session(MishkaAutomation.CodingTask.t()) :: :ok
  def session(%{machine_id: nil}), do: :ok

  def session(task) do
    task = Ash.load!(task, [machine: [:name, :agent]], tenant: task.site_id, authorize?: false)
    agent = agent(task.agent || task.machine.agent)

    write(task, session_kind(task.state),
      step_run: step_run(task),
      message: session_said(task, agent),
      about: %{project_id: task.project_id},
      meta: %{
        "task_id" => task.id,
        "agent" => agent,
        "machine_id" => task.machine_id,
        "machine" => to_string(task.machine.name),
        "turns" => if(task.turn > 0, do: task.turn),
        "cost" => if(Decimal.gt?(task.cost, 0), do: Decimal.to_float(task.cost)),
        "ms" => worked(task),
        "step_id" => task.step_id
      }
    )
  end

  defp session_kind(:done), do: "agent_session"
  defp session_kind(:failed), do: "agent_failed"
  defp session_kind(:stopped), do: "agent_stopped"

  defp session_said(%{state: :done} = task, agent),
    do:
      plain("default", gettext_noop("{$agent} finished its session: {$told}"),
        agent: agent,
        told: told(task.turn, task.cost)
      )

  defp session_said(%{state: :failed, stopped_why: why}, agent) when is_binary(why),
    do:
      plain("default", gettext_noop("The session of {$agent} failed: {$why}"),
        agent: agent,
        why: Lines.received_text(why)
      )

  defp session_said(%{state: :failed}, agent),
    do: plain("default", gettext_noop("The session of {$agent} failed"), agent: agent)

  defp session_said(%{state: :stopped}, agent),
    do: plain("default", gettext_noop("The session of {$agent} was stopped"), agent: agent)

  @doc """
  The line of a message a chat did not take (`:refused`), of one nobody knows of (`:uncertain`), or of an account the
  chat refuses (`:failing`), with `why`. It holds none of the message's words. The page of the platform has the message.
  """
  @spec channel(:refused | :uncertain | :failing, map(), String.t() | nil) :: :ok
  def channel(moment, %{account: account, room: room} = delivery, why) do
    kind = "channel_#{moment}"

    case RateLimitState.hit("automation_log:#{kind}:#{room.id}", @minute, 1) do
      {:allow, _count} ->
        write(%{site_id: delivery.site_id}, kind,
          message: channel_said(moment, Rooms.label(named(room), account), why),
          meta: %{"channel" => account.platform, "account_id" => account.id, "room" => room.id}
        )

      _said_this_minute ->
        :ok
    end
  end

  # A private chat goes by the name of its person, which is not everyone's to read.
  defp named(%{kind: :direct} = room), do: %{room | name: gettext("A private chat")}
  defp named(room), do: room

  defp channel_said(:refused, room, why),
    do:
      plain("default", gettext_noop("{$room} did not take a message: {$why}"),
        room: room,
        why: Lines.received_text(why || "")
      )

  defp channel_said(:uncertain, room, _why),
    do:
      plain(
        "default",
        gettext_noop("Nobody knows whether {$room} took a message, so it is not sent again"),
        room: room
      )

  defp channel_said(:failing, room, why),
    do:
      plain(
        "default",
        gettext_noop("The chat of {$room} refuses the account of the site: {$why}"),
        room: room,
        why: Lines.received_text(why || "")
      )

  @doc """
  What a coding agent told of its session, its `turns` and its `cost` in dollars, the cost with `places`
  digits. An agent on somebody's machine may tell neither, which is not the same as none.

      iex> MishkaAutomation.Run.SiteLines.told(14, Decimal.new("0.58"))
      "14 turns, $0.58"
      iex> MishkaAutomation.Run.SiteLines.told(0, 0)
      "it told no turns and no cost"
  """
  @spec told(non_neg_integer() | nil, Decimal.t() | number() | nil, pos_integer()) :: String.t()
  def told(turns, cost, places \\ 2) do
    turns = turns || 0
    cost = decimal(cost)

    case {turns > 0, Decimal.gt?(cost, 0)} do
      {true, true} ->
        turns(turns) <> ", " <> Words.cost(cost, 0, places)

      {true, false} ->
        turns(turns) <> ", " <> gettext("it told no cost")

      {false, true} ->
        Words.cost(cost, 0, places) <> ", " <> gettext("it told no turns")

      {false, false} ->
        gettext("it told no turns and no cost")
    end
  end

  defp turns(count),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 turn}}\n* {{{$count} turns}}"
        ),
        count: count
      )

  defp decimal(nil), do: Decimal.new(0)
  defp decimal(cost) when is_float(cost), do: Decimal.from_float(cost)
  defp decimal(cost), do: Decimal.new(cost)

  defp agent(key) do
    case Plugins.fetch(:coding_agents, key) do
      {:ok, module} -> module.info().label
      :error -> gettext("A coding agent")
    end
  end

  defp worked(%{claimed_at: %DateTime{} = from, ended_at: %DateTime{} = to}),
    do: max(DateTime.diff(to, from, :millisecond), 0)

  defp worked(_task), do: nil

  defp step_run(%{run_id: run_id, step_id: step_id, visit: visit} = task)
       when is_binary(run_id) and is_binary(step_id) do
    StepRun
    |> Ash.Query.filter(run_id == ^run_id and step_id == ^step_id and visit == ^(visit || 1))
    |> Ash.Query.sort(attempt: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:id])
    |> Ash.read_one!(tenant: task.site_id, authorize?: false)
  end

  defp step_run(_task), do: nil

  # A line of the run it names, else one of the site.
  defp write(%{run_id: run_id, site_id: site_id}, kind, opts) when is_binary(run_id),
    do: %{id: run_id, site_id: site_id} |> Journal.write(kind, opts) |> kept(kind)

  defp write(%{site_id: site_id}, kind, opts),
    do: site_id |> Journal.outside(kind, opts) |> kept(kind)

  defp kept({:ok, _line}, _kind), do: :ok
  defp kept({:error, error}, kind), do: Lines.not_written("#{kind} line", error)
end
