# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MemoryTest do
  @moduledoc """
  Starting memory runs (#142, `MishkaAutomation.Memory`): off until a master turns them on for
  the site, refused past a site's own limits while another site still runs, a place given back
  when a run ends, crashes or is killed, the run's answer to a caller that waits, its telemetry
  with no input in it, the counts, the last failures and the sampled rows, and no database query
  for a thousand runs.
  """
  # The sites list is one global setting, the step types plugged in and the admission's tables
  # are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.{Admission, Stats, Watcher}
  alias MishkaCmsCore.Settings

  @run [:mishka_cms, :automation_memory, :run]
  @rejected @run ++ [:rejected]
  @level [:mishka_cms, :automation_memory, :admission, :level]
  @released @run ++ [:released]

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)
    one = create_site!().id
    other = create_site!().id
    {:ok, _on} = Settings.put(Memory.sites_key(), [one, other])
    %{one: one, other: other}
  end

  defp tries(site_id, limits \\ %{}),
    do:
      plan!([%{"id" => "t", "type" => "test.memory_tries"}], [], site_id: site_id, limits: limits)

  defp held(plan) do
    {:ok, %{pid: pid}} = Memory.start(plan, %{"answer" => "hold", "pid" => self()})
    assert_receive {:tried, "t", 1, _key}
    pid
  end

  # Lets the held runs of `site_id` end, and waits until their watchers gave their places back.
  defp let_go(pids, site_id) do
    ref = watch_telemetry([@released])
    Enum.each(pids, &send(&1, :go))

    for _pid <- pids,
        do: assert_receive({@released, ^ref, _in_flight, %{site_id: ^site_id, reason: :normal}})

    :telemetry.detach(ref)
  end

  test "memory runs are off until a master turns them on for the site" do
    ref = watch_telemetry([@rejected])
    off = create_site!().id
    plan = tries(off)

    assert {:error, :off} = Memory.start(plan, %{})
    assert_receive {@rejected, ^ref, %{count: 1}, %{site_id: ^off, reason: :off}}
    assert Stats.counts(plan.workflow_id).refused == 1
    refute Memory.on?(off)
    refute Memory.on?(nil)
  end

  test "a caller that waits gets the run's answer, and its telemetry holds no input", ctx do
    ref = watch_telemetry([@run ++ [:start], @run ++ [:stop]])
    plan = tries(ctx.one)
    workflow_id = plan.workflow_id

    assert {:ok, %{output: %{"visit" => 1}, steps: 1}} =
             Memory.call(plan, %{"secret" => "x"}, key: "evt-1")

    assert_receive {[_, _, :run, :start], ^ref, _, %{run_key: "evt-1", site_id: _} = start}
    assert_receive {[_, _, :run, :stop], ^ref, %{duration: _}, %{outcome: :ok, steps: 1} = stop}
    refute inspect(start) =~ "secret"
    refute inspect(stop) =~ "secret"
    assert %{started: 1, ok: 1, failed: 0} = Stats.counts(workflow_id)
  end

  test "a site at its own limit is refused while another site still runs", ctx do
    {:ok, _two} = Settings.put("automation.memory.at_once", 2, site_id: ctx.one)
    ref = watch_telemetry([@rejected])
    one = tries(ctx.one)
    other = tries(ctx.other)

    holding = [held(one), held(one)]
    assert Admission.in_flight(ctx.one) == 2

    assert {:error, :site_limit} = Memory.start(one, %{})
    assert_receive {@rejected, ^ref, _, %{site_id: site_id, reason: :site_limit}}
    assert site_id == ctx.one
    assert {:ok, _answer} = Memory.call(other, %{})

    let_go(holding, ctx.one)
    assert Admission.in_flight(ctx.one) == 0
    assert {:ok, _answer} = Memory.call(one, %{})
  end

  test "a site's starts a second, and the node's places, have their own limits" do
    site = Ecto.UUID.generate()
    limits = %{at_once: 100, per_second: 2, node: 1_000_000}

    assert :ok = Admission.take(site, limits, 10)
    assert :ok = Admission.take(site, limits, 10)
    assert {:error, :rate_limit} = Admission.take(site, limits, 10)
    assert :ok = Admission.take(site, limits, 11)
    for _three <- 1..3, do: Admission.untake(site)

    full = %{limits | node: Admission.in_flight(:node)}
    assert {:error, :node_limit} = Admission.take(Ecto.UUID.generate(), full, 12)
    assert Admission.in_flight(site) == 0
  end

  test "a run whose step raises, or that is killed, gives its place back, and is counted", ctx do
    ref = watch_telemetry([@released])
    plan = tries(ctx.one)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert {:crashed, %{error: "The run stopped before it answered."}} =
                 Memory.call(plan, %{"answer" => "raise"}, key: "raised")
      end)

    assert log =~ "The step broke."
    assert_receive {@released, ^ref, _in_flight, %{run_key: "raised", reason: :crashed}}

    pid = held(plan)
    Process.exit(pid, :kill)
    assert_receive {@released, ^ref, %{in_flight: _n}, %{reason: :crashed} = killed}
    assert killed.site_id == ctx.one
    assert Admission.in_flight(ctx.one) == 0

    assert %{started: 2, crashed: 2} = Stats.counts(plan.workflow_id)
    assert [%{outcome: :crashed}, %{outcome: :crashed}] = Memory.failures(plan.workflow_id)
  end

  defp short_runs do
    kept = Application.get_env(:mishka_automation, :memory)
    Application.put_env(:mishka_automation, :memory, max_run_ms: 100)
    on_exit(fn -> Application.put_env(:mishka_automation, :memory, kept || []) end)
  end

  test "a run past its deadline is stopped by its watcher, and its caller hears it timed out",
       ctx do
    short_runs()
    ref = watch_telemetry([@released])
    plan = tries(ctx.one)
    task = Task.async(fn -> Memory.call(plan, %{"answer" => "hold"}, key: "late") end)

    assert_receive {@released, ^ref, _in_flight, %{run_key: "late", reason: :timeout}}

    assert {:timeout, %{error: "The run took longer than it may, so it was stopped."}} =
             Task.await(task)

    assert Admission.in_flight(ctx.one) == 0
    assert %{timeout: 1} = Stats.counts(plan.workflow_id)
  end

  test "a step that traps exits is killed a second after its deadline", ctx do
    short_runs()
    ref = watch_telemetry([@released])
    plan = tries(ctx.one)

    {:ok, %{pid: pid}} =
      Memory.start(plan, %{"answer" => "trap", "pid" => self()}, key: "trapped")

    assert_receive {:tried, "t", 1, _key}
    monitor = Process.monitor(pid)

    assert_receive {:DOWN, ^monitor, :process, ^pid, :killed}
    assert_receive {@released, ^ref, _in_flight, %{run_key: "trapped", reason: :timeout}}
    assert Admission.in_flight(ctx.one) == 0
  end

  test "a watcher that restarts watches its runs again, and gives their places back", ctx do
    ref = watch_telemetry([@released])
    plan = tries(ctx.one)
    pids = for _two <- 1..2, do: held(plan)

    for partition <-
          Admission.runs()
          |> Enum.filter(&(&1.pid in pids))
          |> Enum.map(& &1.partition)
          |> Enum.uniq() do
      watcher = Watcher.of(partition)
      monitor = Process.monitor(watcher)
      Process.exit(watcher, :kill)
      assert_receive {:DOWN, ^monitor, :process, _pid, :killed}
    end

    # A call to the supervisor is answered once it has started its children again.
    PartitionSupervisor.which_children(MishkaAutomation.Memory.Watch)

    Enum.each(pids, &send(&1, :go))
    for _two <- 1..2, do: assert_receive({@released, ^ref, _n, %{reason: :normal}})
    assert Admission.in_flight(ctx.one) == 0
  end

  test "each second the admission tells how many runs are in flight, by site", ctx do
    ref = watch_telemetry([@level])
    pid = held(tries(ctx.one))
    one = ctx.one

    assert_receive {@level, ^ref, %{in_flight: n}, %{sites: %{^one => 1}}}
    assert n >= 1
    let_go([pid], ctx.one)
  end

  test "an input over the cap, or a level below the plan's, is refused", ctx do
    plan = tries(ctx.one)
    big = %{"body" => String.duplicate("x", 300 * 1024)}
    assert {:error, :too_large} = Memory.start(plan, big)

    http =
      plan!(
        [
          %{
            "id" => "h",
            "type" => "http",
            "settings" => %{"method" => "POST", "url" => "https://example.com"}
          }
        ],
        [],
        site_id: ctx.one
      )

    assert {:error, :not_memory_capable} = Memory.start(http, %{}, level: 2)
  end

  test "the last failures of a workflow are kept, the newest first, its input only when asked",
       ctx do
    plan = tries(ctx.one, %{"memory" => %{"keep_failures" => 3}})

    for n <- 1..5 do
      assert {:failed, _answer} =
               Memory.call(plan, %{"answer" => "final", "n" => n}, key: "k#{n}")
    end

    assert [
             %{key: "k5", error: "It will not work.", step: "t", outcome: :failed, input: nil},
             %{key: "k4"},
             %{key: "k3"}
           ] =
             Memory.failures(plan.workflow_id)

    kept = tries(ctx.one, %{"memory" => %{"keep_failure_input" => true}})
    assert {:failed, _answer} = Memory.call(kept, %{"answer" => "final"})
    assert [%{input: %{"answer" => "final"}}] = Memory.failures(kept.workflow_id)
  end

  test "a thousand memory runs make no database query" do
    site_id = create_site!().id
    {:ok, _on} = Settings.put(Memory.sites_key(), [site_id])
    {:ok, _many} = Settings.put("automation.memory.at_once", 1_000, site_id: site_id)

    plan =
      plan!(
        [
          %{
            "id" => "known",
            "type" => "condition",
            "settings" => %{
              "match" => "all",
              "rules" => [%{"path" => "input.n", "op" => "gte", "value" => 0}]
            }
          },
          %{
            "id" => "map",
            "type" => "script.lua",
            "settings" => %{"code" => "return { n = input().input.n }"}
          },
          %{"id" => "said", "type" => "flow.log", "settings" => %{"message" => "{{input.n}}"}}
        ],
        [
          %{"from" => "known", "to" => "map", "on" => "true"},
          %{"from" => "map", "to" => "said", "on" => "ok"}
        ],
        site_id: site_id,
        limits: %{"memory" => %{"sample_every" => 1_000_000}}
      )

    assert {:ok, _warm} = Memory.call(plan, %{"n" => 0})

    {answers, queried} =
      queries_anywhere(fn ->
        ref = make_ref()

        for n <- 1..1_000 do
          {:ok, _started} = Memory.start(plan, %{"n" => n}, reply_to: {self(), ref})
        end

        for _n <- 1..1_000 do
          assert_receive {^ref, outcome, _answer}
          outcome
        end
      end)

    assert Enum.frequencies(answers) == %{ok: 1_000}
    assert queried == []
    assert Stats.counts(plan.workflow_id).ok == 1_001
  end

  test "a sampled run is kept as a Run row in memory mode, and the minute's counts as a row",
       ctx do
    workflow = memory_workflow!(ctx)
    {:ok, plan} = Memory.Plan.fetch(workflow.live_version_id)

    for n <- 1..4, do: assert({:ok, _answer} = Memory.call(plan, %{"n" => n}))
    assert {:failed, _answer} = Memory.call(plan, %{"answer" => "final"})

    Stats.flush_samples()
    Stats.flush()

    runs =
      MishkaAutomation.Run
      |> Ash.read!(tenant: workflow.site_id, authorize?: false)
      |> Enum.filter(&(&1.workflow_id == workflow.id))

    assert Enum.all?(runs, &(&1.mode == :memory))
    assert Enum.frequencies_by(runs, & &1.state) == %{succeeded: 2, failed: 1}

    assert [%{started: 5, ok: 4, failed: 1}] =
             Ash.read!(MishkaAutomation.MemoryStat, tenant: workflow.site_id, authorize?: false)
  end

  defp memory_workflow!(ctx) do
    site = automation_site(%{})
    {:ok, _on} = Settings.put(Memory.sites_key(), [site.site.id, ctx.one])

    draft = %{
      "meta" => %{"name" => "Sampled"},
      "triggers" => [%{"type" => "webhook", "settings" => %{"verify" => "none"}}],
      "groups" => [%{"key" => "g", "name" => "G"}],
      "steps" => [%{"id" => "t", "group" => "g", "type" => "test.memory_tries", "name" => "T"}],
      "limits" => %{"run_mode" => "memory", "memory" => %{"sample_every" => 2}}
    }

    %{project_id: site.project.id, draft: draft}
    |> create_workflow!(opts(site))
    |> MishkaAutomation.publish_workflow!(opts(site))
  end

  defp queries_anywhere(fun) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    test = self()
    handler = "memory-queries-#{inspect(test)}"

    :ok =
      :telemetry.attach(
        handler,
        repo.config()[:telemetry_prefix] ++ [:query],
        &__MODULE__.queried/4,
        test
      )

    result =
      try do
        fun.()
      after
        :telemetry.detach(handler)
      end

    {result, drained([])}
  end

  @doc false
  def queried(_event, _measurements, meta, test), do: send(test, {:memory_query, meta[:source]})

  defp drained(found) do
    receive do
      {:memory_query, source} -> drained([source | found])
    after
      0 -> Enum.reverse(found)
    end
  end
end
