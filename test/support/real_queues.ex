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
  brings it back.
  """
  use ExUnit.CaseTemplate

  import ExUnit.Assertions
  import MishkaAutomation.Test.Factory
  import MishkaCmsCore.Test.Factory

  alias MishkaAutomation.{Engine, Repo, Run}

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
      Repo.query!("DELETE FROM oban_jobs WHERE queue LIKE 'automation%'")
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
    end)

    opts = [actor: admin, tenant: site.id]
    :ok = Engine.ensure_started()
    %{site: site, opts: opts, project: create_project!(%{name: "Real"}, opts)}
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
  Hears `pattern` (with a `when`, like `assert_receive/2`) while the engine works: each table it reads
  or writes starts the wait again, so a slow machine is not taken for an engine that stands still.
  Oban's own looking for jobs is no work, nor is a bare `begin` or `commit`, which Oban sends with
  each look. An engine that stands still is named with its live runs and its jobs that are not done.
  """
  defmacro assert_hears(pattern) do
    heard = [{:->, [], [[pattern], true]}]

    quote do
      MishkaAutomation.Test.RealQueues.hears(
        fn -> receive(do: unquote(heard), after: (0 -> false)) end,
        unquote(Macro.to_string(pattern))
      )
    end
  end

  @doc false
  def hears(heard?, wanted) do
    test = self()
    event = Repo.config()[:telemetry_prefix] ++ [:query]
    :ok = :telemetry.attach({__MODULE__, test}, event, &__MODULE__.queried/4, test)

    try do
      heard(heard?, wanted)
    after
      :telemetry.detach({__MODULE__, test})
    end
  end

  @doc false
  def queried(_event, _took, %{source: nil}, _test), do: :ok
  def queried(_event, _took, %{source: "oban" <> _table}, _test), do: :ok
  def queried(_event, _took, _query, test), do: send(test, :engine_works)

  defp heard(heard?, wanted) do
    if heard?.() do
      :ok
    else
      receive do
        :engine_works -> heard(heard?, wanted)
      after
        ExUnit.configuration()[:assert_receive_timeout] ->
          heard?.() or flunk("the engine stands still, and never said #{wanted}\n" <> standing())
      end
    end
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
          "FROM oban_jobs WHERE state NOT IN ('completed', 'cancelled')"
      )

    Enum.map_join([{"run", runs}, {"job", jobs}], "\n", fn {kind, %{rows: rows}} ->
      Enum.map_join(rows, "\n", &"#{kind} #{inspect(&1, printable_limit: 2_000)}")
    end)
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

  # Oban, the engine's Jido instance and the step tasks, each with every process started under it.
  defp tree do
    instances =
      for {_id, pid, _type, _modules} <- DynamicSupervisor.which_children(@instances),
          is_pid(pid),
          do: pid

    tops = [Oban.whereis(Oban) | instances]
    steps = Process.whereis(@steps)

    for pid <- Process.list(),
        pid not in [steps, self()],
        pid in tops or Enum.any?([steps | tops], &(&1 in ancestors(pid))),
        do: pid
  end

  defp ancestors(pid) do
    case Process.info(pid, :dictionary) do
      {:dictionary, dictionary} ->
        dictionary |> Keyword.get(:"$ancestors", []) |> Enum.map(&pid/1)

      nil ->
        []
    end
  end

  defp pid(name) when is_atom(name), do: Process.whereis(name)
  defp pid(pid), do: pid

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

    assert_receive {^event, ^ref, _took, %{rescued_jobs: rescued, discarded_jobs: discarded}}
                   when rescued != [] or discarded != []

    :telemetry.detach(ref)
    :ok = stop_supervised(Oban)
    :ok = Engine.ensure_started()
    start_oban!()
    AshOban.schedule(Run, :advance)
    :ok
  end
end
