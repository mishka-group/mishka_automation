# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HostNode do
  @moduledoc """
  A server of its own with a host on it, to be stopped for real: a VM whose host application depends
  on Automation, as the CMS does, and starts the repo, the caches, Oban, the endpoint and the engine in the
  CMS's order (`MishkaCms.Application`). OTP stops the applications in the reverse of the order they
  started in, so the host's tree is gone before Automation's own stop.

      host = HostNode.start!()
      HostNode.work_and_stop!(host, %{site_id: site.id, ...})

  It uses the suite's database, so what a test commits is there on both, and what the server wrote
  before it was gone is read by the test. It is no part of a cluster.
  """

  use Application

  alias MishkaAutomation.Guard.Counts
  alias MishkaAutomation.{Memory, Repo, StepType, TestEndpoint}
  alias MishkaAutomation.Memory.Connections
  alias MishkaAutomation.Receipts.Writer
  alias MishkaAutomation.Triggers.{DeepStops, TurnedAway}
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Supervision
  alias MishkaCmsCore.Test.Installer

  @drains [:mishka_cms, :automation_memory, :drain, :start]
  @stops [:oban, :engine, :shutdown, :stop]

  @impl true
  def start(_type, _args) do
    children =
      Enum.concat([
        [Repo],
        Supervision.children(:caches),
        [{Oban, Application.fetch_env!(:mishka_automation, Oban)}, TestEndpoint],
        Supervision.children(:engine),
        [{AshAuthentication.Supervisor, [otp_app: :mishka_automation]}]
      ])

    Supervisor.start_link(children, strategy: :one_for_one)
  end

  @doc "Starts the server and waits until its host and every plugin are up."
  @spec start!() :: pid()
  def start! do
    {:ok, peer, _node} = :peer.start(%{connection: :standard_io})

    # The modules this suite uses are loaded at once, not one after the other as they are called.
    used = for {module, file} when is_list(file) <- :code.all_loaded(), do: module
    :ok = :peer.call(peer, :code, :add_pathsa, [:code.get_path(), :cache])
    _loaded = :peer.call(peer, :code, :ensure_modules_loaded, [used], 60_000)

    ExUnit.Callbacks.on_exit(fn -> if Process.alive?(peer), do: :peer.stop(peer) end)
    mnesia = Path.join(System.tmp_dir!(), "automation_host_#{System.unique_integer([:positive])}")
    ExUnit.Callbacks.on_exit(fn -> File.rm_rf!(mnesia) end)
    :ok = :peer.call(peer, __MODULE__, :boot, [env(mnesia)], 60_000)
    peer
  end

  # The suite's config, with real connections and queues that work, as a server has them.
  defp env(mnesia) do
    for {app, _what, _version} <- Application.loaded_applications(),
        app not in [:kernel, :stdlib] do
      {app, app |> Application.get_all_env() |> served(app, mnesia)}
    end
  end

  defp served(env, :mishka_automation, _mnesia) do
    oban = [
      repo: Repo,
      notifier: Oban.Notifiers.Isolated,
      peer: Oban.Peers.Isolated,
      plugins: [],
      # No job begins before what it calls is stubbed.
      queues: for({queue, limit} <- env[:oban_queues], do: {queue, limit: limit, paused: true}),
      stage_interval: 20
    ]

    env
    |> Keyword.update!(Repo, &Keyword.merge(&1, pool: DBConnection.ConnectionPool, pool_size: 10))
    |> Keyword.put(Oban, oban)
  end

  defp served(env, :mishka_installer, mnesia),
    do: Keyword.update!(env, MishkaInstaller.MnesiaRepo, &Keyword.put(&1, :mnesia_dir, mnesia))

  defp served(env, _app, _mnesia), do: env

  # Esbuild and Tailwind ask Mix whether it runs a project.
  @doc false
  def boot(env) do
    :ok = Application.put_all_env(env, persistent: true)

    :ok =
      :application.load(
        {:application, :automation_host,
         vsn: ~c"1", mod: {__MODULE__, []}, applications: [:mishka_automation]}
      )

    {:ok, _started} = Application.ensure_all_started([:mix, :automation_host])
    Installer.await(MishkaAutomation.Application.plugins())
  end

  @doc """
  Has the server do what `work` names, and stops it in the middle of it, as a deploy does; answers once
  the server is gone. `work` holds the `:site_id`, the `:receipt` an agent's call left, a `:trigger` whose
  calls were turned away, whose door counted a message and whose `:event` came too deep, the `:connection` just used, and the memory
  `:version_id` to run. Its run and the call of a step a queue took before are at work as the stop
  comes, and end after it.
  """
  @spec work_and_stop!(pid(), map()) :: :ok
  def work_and_stop!(peer, work) do
    monitor = Process.monitor(peer)
    :ok = :peer.cast(peer, __MODULE__, :work_and_stop, [work])
    receive(do: ({:DOWN, ^monitor, :process, ^peer, _reason} -> :ok))
  end

  @doc false
  def work_and_stop(%{site_id: site_id} = work) do
    here = self()
    Req.Test.set_req_test_to_shared(%{})
    Req.Test.stub(StepType.Net, &answered(&1, here))
    :ok = SettingsState.put(site_id, "mishka_automation.installed", "0.0.1")
    :ok = SettingsState.put(nil, Memory.sites_key(), [site_id])

    :ok = Oban.resume_all_queues()
    receive(do: ({:called, "queued"} -> :ok))
    {:ok, plan} = Memory.Plan.fetch(work.version_id)
    {:ok, _run} = Memory.start(plan, %{})
    receive(do: ({:called, "memory"} -> :ok))

    for _call <- 1..3, do: TurnedAway.count(work.trigger, :turned_away)
    DeepStops.count(site_id, work.event)
    {:ok, 1} = Counts.up({site_id, work.trigger.id, "all"}, 0)
    Connections.noted(work.connection, false)
    Writer.hand_over(work.receipt)
  after
    :init.stop()
    # What it stubbed is its own, so it stays to the end.
    Process.sleep(:infinity)
  end

  # A memory run's call is answered as the memory runs are drained, a queued step's as the queues stop.
  defp answered(conn, here) do
    [step] = conn.path_info
    event = if step == "memory", do: @drains, else: @stops
    ref = :telemetry_test.attach_event_handlers(self(), [event])
    send(here, {:called, step})
    receive(do: ({^event, ^ref, _measured, _meta} -> Req.Test.json(conn, %{"done" => step})))
  end
end
