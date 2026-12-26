# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.RealQueues do
  @moduledoc """
  The case of an engine test the sandbox cannot hold: every process has its own connection, what it
  writes is committed, and Oban runs its queues, so locks, filters and the end of a process are the
  real ones. `async: false`, and with no other suite on the same database: its site, its people and
  its jobs are deleted at its end, and the permissions with them.

      use MishkaAutomation.Test.RealQueues

  Each test gets `site`, `opts` (its admin and tenant) and `project`, with the queues running.
  `kill_server!/0` ends what a server runs as a lost server does, and `start_server!/0`
  brings it back; `restart_server!/1` stops it as a deploy does and starts it again.
  """
  use ExUnit.CaseTemplate

  import ExUnit.Assertions
  import MishkaAutomation.Test.Factory
  import MishkaCmsCore.Test.Factory

  alias MishkaAutomation.{Engine, Repo, Run}
  alias MishkaAutomation.Triggers.Taps

  @instances MishkaAutomation.Engine.Instances
  @steps MishkaAutomation.Engine.Steps

  using do
    quote do
      import MishkaAutomation.Test.Case, only: [plug_in: 2, stub_net: 1]
      import MishkaAutomation.Test.Factory
      import MishkaAutomation.Test.RealQueues
    end
  end

  setup_all do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)
    :ok = Supervisor.terminate_child(MishkaCmsCore.TestSupervisor, Oban)

    on_exit(fn ->
      {:ok, _oban} = Supervisor.restart_child(MishkaCmsCore.TestSupervisor, Oban)

      Repo.query!(
        "DELETE FROM oban_jobs WHERE queue LIKE 'automation%' OR queue = 'knowledge_eval'"
      )

      # the permission the factory made is global; the sandboxed tests make their own
      Repo.query!("DELETE FROM user_permissions")
      Repo.query!("DELETE FROM permissions")
      Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    end)

    :ok
  end

  setup do
    start_oban!()

    # committed rows outlive the run, so names must not repeat across runs
    u = "#{System.os_time(:microsecond)}#{System.unique_integer([:positive])}"
    site = create_site!(host: "real#{u}.example.com", name: "Real #{u}")

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: site.id,
        email: "real#{u}@example.com"
      )

    on_exit(fn ->
      id = Ecto.UUID.dump!(site.id)

      Repo.query!(
        "DELETE FROM user_permissions WHERE user_id IN (SELECT id FROM users WHERE site_id = $1)",
        [id]
      )

      Repo.query!("DELETE FROM users WHERE site_id = $1", [id])
      Repo.query!("DELETE FROM sites WHERE id = $1", [id])

      # The events its workflows listened on are not heard for the next test.
      Taps.put(site.id, %{})
      :sys.get_state(Taps)
    end)

    opts = [actor: admin, tenant: site.id]
    :ok = Engine.ensure_started()
    %{site: site, opts: opts, project: create_project!(%{name: "Real"}, opts)}
  end

  @doc "Stops the queues as a deploy does, with their grace, and starts them again, `more` in Oban's config."
  @spec restart_server!(keyword()) :: pid()
  def restart_server!(more \\ []) do
    if pid = Oban.whereis(Oban), do: Supervisor.stop(pid, :shutdown)
    start_oban!(more)
  end

  # A leader, so a job put back into its queue is found at once.
  defp start_oban!(more \\ []) do
    [
      repo: Repo,
      testing: :disabled,
      notifier: Oban.Notifiers.Isolated,
      peer: Oban.Peers.Isolated,
      plugins: [],
      queues: [automation: 4, automation_runs: 4, automation_branches: 4],
      stage_interval: 20
    ]
    |> Keyword.merge(more)
    |> then(&Supervisor.child_spec({Oban, &1}, id: Oban, restart: :temporary))
    |> start_supervised!()
  end

  @doc """
  Hears `pattern` (with a `when`, like `assert_receive/2`) while the engine works: each query of its
  jobs starts the wait again, so a slow machine is not taken for an engine that stands still. What
  Oban, a page or another part of the server asks the database is no work of the engine. A job that
  computes sends no query and still works; the engine stands still when none of its processes came
  further between two waits, and is named then, with its live runs and its jobs that are not done.
  Answers the message it heard.
  """
  defmacro assert_hears(pattern) do
    message = Macro.unique_var(:message, __MODULE__)

    named =
      case pattern do
        {:when, meta, [shape, guard]} -> {:when, meta, [{:=, [], [shape, message]}, guard]}
        shape -> {:=, [], [shape, message]}
      end

    heard = [{:->, [], [[named], {:ok, message}]}]

    quote do
      MishkaAutomation.Test.RealQueues.hears(
        fn -> receive(do: unquote(heard), after: (0 -> nil)) end,
        unquote(Macro.to_string(pattern))
      )
    end
  end

  @doc false
  def hears(heard?, wanted) do
    test = self()
    event = Repo.config()[:telemetry_prefix] ++ [:query]
    :ok = :telemetry.attach({__MODULE__, test}, event, &__MODULE__.queried/4, {test, tops()})

    try do
      heard(heard?, wanted, %{})
    after
      :telemetry.detach({__MODULE__, test})
    end
  end

  @doc false
  def queried(_event, _took, _query, {test, tops}),
    do: if(at_work?(Process.get(), tops), do: send(test, :engine_works))

  defp heard(heard?, wanted, before) do
    case heard?.() do
      {:ok, message} ->
        message

      nil ->
        receive do
          :engine_works -> heard(heard?, wanted, before)
        after
          ExUnit.configuration()[:assert_receive_timeout] ->
            now = at_work()

            if further?(now, before),
              do: heard(heard?, wanted, now),
              else: stands_still(heard?.(), wanted)
        end
    end
  end

  defp stands_still({:ok, message}, _wanted), do: message

  defp stands_still(nil, wanted),
    do: flunk("the engine stands still, and never said #{wanted}\n" <> standing())

  # To be asked how far it came costs an idle process a few reductions too.
  @idle 10_000

  defp further?(now, before),
    do: Enum.any?(now, fn {pid, count} -> count - Map.get(before, pid, 0) > @idle end)

  # How far each process of the engine's jobs has come.
  defp at_work do
    tops = tops()

    for pid <- Process.list(),
        {:dictionary, dictionary} <- [Process.info(pid, :dictionary)],
        at_work?(dictionary, tops),
        {:reductions, count} <- [Process.info(pid, :reductions)],
        into: %{},
        do: {pid, count}
  end

  # What an engine that stands still left: the runs that have not ended and the jobs not done.
  defp standing do
    runs =
      Repo.query!(
        "SELECT id::text, state, current_step_id FROM mishka_automation_runs " <>
          "WHERE state NOT IN ('succeeded', 'failed', 'cancelled', 'skipped')"
      )

    jobs =
      Repo.query!(
        "SELECT id, state, worker, attempt, scheduled_at, errors[array_upper(errors, 1)] ->> 'error' " <>
          "FROM oban_jobs WHERE queue LIKE 'automation%' AND state NOT IN ('completed', 'cancelled')"
      )

    Enum.map_join([{"run", runs}, {"job", jobs}], "\n", fn {kind, %{rows: rows}} ->
      Enum.map_join(rows, "\n", &"#{kind} #{inspect(&1, printable_limit: 2_000)}")
    end)
  end

  @doc """
  Stops the engine at one moment: the process that sends the engine's `nth` query from now on, or the
  first one `nth` says yes to (handed the query's telemetry), works no more after it, until
  `kill_server!/0`, and the test hears `{:stands, query}`. Only the engine's jobs and what runs
  under them are counted.
  """
  @spec stand_after!(pos_integer() | (map() -> boolean())) :: :ok
  def stand_after!(nth) do
    name = {__MODULE__, :moment}
    :telemetry.detach(name)
    event = Repo.config()[:telemetry_prefix] ++ [:query]
    moment = {self(), :atomics.new(1, []), nth, tops()}
    :ok = :telemetry.attach(name, event, &__MODULE__.moment/4, moment)
    on_exit(fn -> :telemetry.detach(name) end)
  end

  @doc false
  def moment(_event, _took, query, {test, count, nth, tops}) do
    if at_work?(Process.get(), tops) and moment?(nth, query, count) do
      send(test, {:stands, query.query})
      Process.sleep(:infinity)
    end
  end

  defp moment?(nth, _query, count) when is_integer(nth), do: :atomics.add_get(count, 1, 1) == nth
  defp moment?(says, query, count), do: says.(query) and :atomics.add_get(count, 1, 1) == 1

  # Oban's own servers stand beside the jobs, under the same supervisors.
  defp at_work?(dictionary, tops),
    do:
      dictionary |> Keyword.get(:"$ancestors", []) |> Enum.any?(&(&1 in tops)) and
        not server_of_oban?(Keyword.get(dictionary, :"$initial_call"))

  defp server_of_oban?({module, :init, _arity}),
    do: module |> Atom.to_string() |> String.starts_with?("Elixir.Oban.")

  defp server_of_oban?(_job), do: false

  defp registered(pid) do
    case Process.info(pid, :registered_name) do
      {:registered_name, name} -> name
      _none -> pid
    end
  end

  # What a server runs of the engine: Oban, the engine's Jido instance and the step tasks.
  defp tops do
    instances =
      for {_id, pid, _type, _modules} <- DynamicSupervisor.which_children(@instances),
          is_pid(pid),
          do: pid

    Enum.flat_map(
      [Oban.whereis(Oban), Process.whereis(@steps) | instances],
      &Enum.uniq([&1, registered(&1)])
    )
  end

  @doc """
  Kills every process of the queues and of the engine at once, as a server that lost its power
  leaves them: no process cleans up, writes an end or gives its job back. Answers once all are gone.
  """
  @spec kill_server!() :: :ok
  def kill_server! do
    [_ | _] = tree = tree()
    # The instance's own supervisor would start it again before its last process is gone, and a
    # test that kills it often would pass its limit.
    :ok = :sys.suspend(@instances)
    refs = Map.new(tree, &{Process.monitor(&1), &1})
    Enum.each(tree, &Process.exit(&1, :kill))
    for {ref, pid} <- refs, do: assert_receive({:DOWN, ^ref, :process, ^pid, _reason})
    :sys.replace_state(@instances, &%{&1 | max_restarts: 1_000_000})
    :sys.resume(@instances)
  end

  # Every process under them, and themselves but the steps' supervisor, which starts no child again.
  defp tree do
    tops = tops()
    steps = Process.whereis(@steps)

    for pid <- Process.list(),
        pid not in [steps, self()],
        pid in tops or Enum.any?(tops, &(&1 in ancestors(pid))),
        do: pid
  end

  defp ancestors(pid) do
    case Process.info(pid, :dictionary) do
      {:dictionary, dictionary} -> Keyword.get(dictionary, :"$ancestors", [])
      nil -> []
    end
  end

  @doc """
  Brings the server back: Oban's own Lifeline gives the jobs the lost server held back to their
  queues, or ends one that was lost with every try it has; the queues run, and the scheduler of
  the runs, which starts every five minutes, gives a run that lost its job a new one.
  """
  @spec start_server!() :: :ok
  def start_server! do
    event = [:oban, :plugin, :stop]
    ref = :telemetry_test.attach_event_handlers(self(), [event])
    start_oban!(queues: [], lifeline: [interval: 10, rescue_after: 1])

    # The first look may begin in the millisecond a job was taken; the second finds every one.
    for _look <- 1..2, do: assert_receive({^event, ^ref, _took, %{plugin: Oban.Lifeline}})

    :telemetry.detach(ref)
    :ok = stop_supervised(Oban)
    :ok = Engine.ensure_started()
    start_oban!()
    AshOban.schedule(Run, :advance)
    :ok
  end
end
