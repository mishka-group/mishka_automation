# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.BenchTest do
  @moduledoc """
  The memory-run benchmark (#142, ADR 0015): a condition, a Lua script and a log, the shape of a
  small webhook workflow, started `AUTOMATION_MEMORY_RUNS` times (20,000) with at most
  `AUTOMATION_MEMORY_AT_ONCE` (2,000) in flight, on a site set to the node's ceilings. Excluded
  by default; run it alone:

      AUTOMATION_MEMORY_RUNS=20000 mix test test/mishka_automation/memory/bench_test.exs --include scale

  It prints the wall time, runs a second, the time from start to answer at p50, p95 and p99, the
  VM's memory before, at its highest and after, and the processes left once every run is down,
  and asserts every run answered, none was refused for good and no place or process is left.
  A start refused for the site's rate waits for one answer and is started again.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.Admission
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
    plan = small_webhook(site_id)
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
