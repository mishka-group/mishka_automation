# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.BenchTest do
  @moduledoc """
  The memory-run benchmark (#142, ADR 0017): a condition, a Lua script and a log, the shape of a
  small webhook workflow, started `AUTOMATION_MEMORY_RUNS` times (20,000) with at most
  `AUTOMATION_MEMORY_AT_ONCE` (2,000) in flight, on a site set to the node's ceilings. Excluded
  by default; run it alone:

      AUTOMATION_MEMORY_RUNS=20000 mix test test/mishka_automation/memory/bench_test.exs --include scale

  It prints the wall time, runs a second, the time from start to answer at p50, p95 and p99, the
  VM's memory before, at its highest and after, and the processes left once every run is down,
  and asserts every run answered, none was refused for good and no place or process is left.
  A start refused for the site's rate waits for one answer, or for the next second when none is
  in flight, and is started again. Each plan is kept as a published one is (`Plan.put/1`).

  The second holds 10,000 runs in flight at once, four sites of 2,500, each at its third step (a
  condition, a log, then a test step that holds until it is let go; no Lua, which cannot carry the
  test's pid), then lets them all go, and prints the time from then to each answer, the memory over idle with
  them in flight, the cost of one `:persistent_term.erase/1` meanwhile and of one bump of the
  node's count in ETS and in atomics; it asserts none was refused, p99 under 400 ms, under 300 MB
  over idle, no query while they start (but the counts' own minute write) and nothing left.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.{Admission, Plan}
  alias MishkaAutomation.Settings.Defaults
  alias MishkaCmsCore.Settings

  @moduletag :scale
  @moduletag timeout: :infinity
  @runs String.to_integer(System.get_env("AUTOMATION_MEMORY_RUNS", "20000"))
  @at_once String.to_integer(System.get_env("AUTOMATION_MEMORY_AT_ONCE", "2000"))

  setup do
    site_id = create_site!().id
    {:ok, _on} = Settings.put(Memory.sites_key(), [site_id])
    keys = Defaults.setting_keys()
    {:ok, _at_once} = Settings.put(keys.memory_at_once, 3_000, site_id: site_id)
    {:ok, _rate} = Settings.put(keys.memory_per_second, 20_000, site_id: site_id)
    %{site_id: site_id}
  end

  test "memory runs: throughput, time to answer, memory and leftovers", %{site_id: site_id} do
    plan = site_id |> small_webhook() |> Plan.put()
    on_exit(fn -> Plan.forget(plan.version_id) end)
    assert {:ok, _warm} = Memory.call(plan, %{"n" => 0})

    :erlang.garbage_collect()
    processes = :erlang.system_info(:process_count)
    before = :erlang.memory(:total)
    ref = make_ref()
    began = System.monotonic_time()

    state =
      drive(plan, ref, %{next: 1, flying: 0, done: 0, times: [], pids: [], refused: 0, peak: 0})

    wall = System.monotonic_time() - began
    for pid <- state.pids, do: down(pid)

    :erlang.garbage_collect()
    left = :erlang.system_info(:process_count) - processes
    times = state.times |> Enum.map(&ms/1) |> Enum.sort()
    seconds = ms(wall) / 1000

    IO.puts("""

    memory runs: #{@runs}, at most #{@at_once} in flight
      wall #{Float.round(seconds, 2)} s, #{round(@runs / seconds)} runs/s
      start to answer: p50 #{at(times, 0.5)} ms, p95 #{at(times, 0.95)} ms, p99 #{at(times, 0.99)} ms, max #{List.last(times)} ms
      memory: before #{mb(before)} MB, highest #{mb(state.peak)} MB, after #{mb(:erlang.memory(:total))} MB
      starts waited on the rate: #{state.refused}
      processes left: #{left}, places held: #{Admission.in_flight(:node)}
    """)

    assert state.done == @runs
    assert Admission.in_flight(site_id) == 0
    assert left <= 0
  end

  test "10,000 runs really in flight across four sites: none refused, memory, leftovers, erase cost" do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)

    sites =
      for _site <- 1..4 do
        site_id = create_site!().id

        {:ok, _at_once} =
          Settings.put(Defaults.setting_keys().memory_at_once, 2_500, site_id: site_id)

        {:ok, _rate} =
          Settings.put(Defaults.setting_keys().memory_per_second, 20_000, site_id: site_id)

        site_id
      end

    {:ok, _on} = Settings.put(Memory.sites_key(), sites)
    gate_heard()
    plans = Enum.map(sites, &(&1 |> held_webhook() |> Plan.put()))
    on_exit(fn -> Enum.each(plans, &Plan.forget(&1.version_id)) end)
    for plan <- plans, do: assert({:ok, _warm} = Memory.call(plan, %{"n" => 0}))

    :erlang.garbage_collect()
    processes = :erlang.system_info(:process_count)
    before = :erlang.memory(:total)
    ref = make_ref()

    {held, queried} =
      queries_anywhere(fn ->
        held =
          for plan <- plans, n <- 1..2_500 do
            assert {:ok, %{pid: pid}} =
                     Memory.start(plan, %{"n" => n, "answer" => "hold", "pid" => self()},
                       reply_to: {self(), {ref, pid_tag(plan, n)}}
                     )

            pid
          end

        for _run <- held do
          assert_receive {:tried, "hold", 1, _key}
          assert_receive {:context, %{step_id: "hold"}}
        end

        held
      end)

    in_flight = Admission.in_flight(:node)
    peak = :erlang.memory(:total)
    {:memory, own} = Process.info(self(), :memory)
    runs = held |> Enum.map(&elem(Process.info(&1, :memory), 1)) |> Enum.sum()
    :persistent_term.put({__MODULE__, :probe}, %{plan: "probe"})
    {erase_us, true} = :timer.tc(fn -> :persistent_term.erase({__MODULE__, :probe}) end)

    let_go = System.monotonic_time()
    Enum.each(held, &send(&1, :go))
    times = for _run <- held, do: answered_after(ref, let_go)
    for pid <- held, do: down(pid)

    :erlang.garbage_collect()
    left = :erlang.system_info(:process_count) - processes
    sorted = times |> Enum.map(&ms/1) |> Enum.sort()
    {ets_ns, atomics_ns} = node_counters()

    IO.puts("""

    memory runs in flight at once: #{in_flight} (four sites of 2,500), three steps, the last held
      let go to answer: p50 #{at(sorted, 0.5)} ms, p99 #{at(sorted, 0.99)} ms, max #{List.last(sorted)} ms
      memory: idle #{mb(before)} MB, with #{in_flight} in flight #{mb(peak)} MB (+#{mb(peak - before)} MB), after #{mb(:erlang.memory(:total))} MB
        of it the runs' own processes #{mb(runs)} MB (#{div(runs, in_flight)} bytes a run), the test's #{mb(own)} MB
      one persistent_term erase with #{in_flight} in flight: #{erase_us} us
      the node count, one bump: ETS update_counter #{ets_ns} ns, atomics add_get #{atomics_ns} ns
      queries while starting: #{length(queried)} #{inspect(Enum.uniq(queried))}
      processes left: #{left}, places held: #{Admission.in_flight(:node)}
    """)

    assert in_flight == 10_000
    assert at(sorted, 0.99) < 400
    assert peak - before < 300 * 1_048_576
    assert Enum.reject(queried, &(&1 == "mishka_automation_memory_stats")) == []
    assert Admission.in_flight(:node) == 0
    for site_id <- sites, do: assert(Admission.in_flight(site_id) == 0)
    assert left <= 0
  end

  defp held_webhook(site_id),
    do:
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
          %{"id" => "map", "type" => "flow.log", "settings" => %{"message" => "{{input.n}}"}},
          %{"id" => "hold", "type" => "test.memory_tries"}
        ],
        [
          %{"from" => "known", "to" => "map", "on" => "true"},
          %{"from" => "map", "to" => "hold", "on" => "ok"}
        ],
        site_id: site_id,
        limits: %{"memory" => %{"sample_every" => 1_000_000}}
      )

  defp pid_tag(plan, n), do: {plan.site_id, n}

  defp answered_after(ref, let_go) do
    receive do
      {{^ref, _tag}, :ok, _answer} -> System.monotonic_time() - let_go
    end
  end

  defp node_counters do
    table = :ets.new(:bench_counter, [:public, :set, write_concurrency: true])
    :ets.insert(table, {:node, 0})
    counter = :atomics.new(1, signed: true)
    times = 1_000_000

    {ets_us, _done} =
      :timer.tc(fn -> for _n <- 1..times, do: :ets.update_counter(table, :node, {2, 1}) end)

    {atomics_us, _done} =
      :timer.tc(fn -> for _n <- 1..times, do: :atomics.add_get(counter, 1, 1) end)

    :ets.delete(table)
    {Float.round(ets_us * 1000 / times, 1), Float.round(atomics_us * 1000 / times, 1)}
  end

  defp small_webhook(site_id),
    do:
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

  defp drive(_plan, _ref, %{done: @runs} = state), do: state

  defp drive(plan, ref, %{next: next, flying: flying} = state)
       when next <= @runs and flying < @at_once do
    started = System.monotonic_time()

    case Memory.start(plan, %{"n" => next}, reply_to: {self(), {ref, started}}) do
      {:ok, %{pid: pid}} ->
        drive(plan, ref, %{state | next: next + 1, flying: flying + 1, pids: [pid | state.pids]})

      {:error, :rate_limit} when flying > 0 ->
        waited = answered(plan, ref, state)
        drive(plan, ref, %{waited | refused: waited.refused + 1})

      {:error, :rate_limit} ->
        next_second()
        drive(plan, ref, %{state | refused: state.refused + 1})

      {:error, reason} ->
        flunk("run #{next} refused with #{flying} in flight: #{inspect(reason)}")
    end
  end

  defp drive(plan, ref, state), do: drive(plan, ref, answered(plan, ref, state))

  defp answered(_plan, ref, state) do
    receive do
      {{^ref, started}, :ok, _answer} ->
        took = System.monotonic_time() - started
        peak = if rem(state.done, 500) == 0, do: :erlang.memory(:total), else: 0

        %{
          state
          | flying: state.flying - 1,
            done: state.done + 1,
            times: [took | state.times],
            peak: max(state.peak, peak)
        }
    end
  end

  # Every run answered and the site's starts of this second are used up: the next second's.
  defp next_second do
    receive do
    after
      1000 - rem(System.system_time(:millisecond), 1000) -> :ok
    end
  end

  defp down(pid) do
    monitor = Process.monitor(pid)
    assert_receive {:DOWN, ^monitor, :process, ^pid, _reason}
  end

  defp ms(native), do: System.convert_time_unit(native, :native, :microsecond) / 1000

  defp at(sorted, share),
    do:
      sorted |> Enum.at(min(length(sorted) - 1, round(share * length(sorted)))) |> Float.round(2)

  defp mb(bytes), do: Float.round(bytes / 1_048_576, 1)
end
