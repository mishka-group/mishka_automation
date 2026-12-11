# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.DrainTest do
  @moduledoc """
  A deploy drains the node's memory runs (#142, ADR 0017): `MishkaAutomation.Memory.drain/1`
  closes the node to new starts, waits for the runs in flight to end, woken by the run that gives
  the last place back, and says how many it left running when it stopped waiting.
  """
  # The node's gate and its count are global.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.Admission
  alias MishkaCmsCore.Settings

  @drain [:mishka_cms, :automation_memory, :drain]
  @released [:mishka_cms, :automation_memory, :run, :released]

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)
    site_id = create_site!().id
    {:ok, _on} = Settings.put(Memory.sites_key(), [site_id])
    gate_heard()
    on_exit(&Admission.open/0)
    plan = plan!([%{"id" => "t", "type" => "test.memory_tries"}], [], site_id: site_id)
    %{plan: plan}
  end

  defp held(plan) do
    {:ok, %{pid: pid}} = Memory.start(plan, %{"answer" => "hold", "pid" => self()})
    assert_receive {:tried, "t", 1, _key}
    pid
  end

  test "a drain refuses new runs and ends when the last run in flight gives its place back",
       ctx do
    ref = watch_telemetry([@drain ++ [:start], @drain ++ [:stop], @released])
    holding = [held(ctx.plan), held(ctx.plan)]

    drain = Task.async(fn -> Memory.drain(60_000) end)
    assert_receive {[_, _, :drain, :start], ^ref, %{count: 2}, _meta}

    assert Admission.closed?()
    assert {:error, :draining} = Memory.start(ctx.plan, %{})

    Enum.each(holding, &send(&1, :go))
    assert Task.await(drain) == 0
    assert_receive {[_, _, :drain, :stop], ^ref, %{left: 0, duration: _}, _meta}
    assert Admission.in_flight(:node) == 0

    for pid <- holding,
        do: assert_receive({@released, ^ref, _in_flight, %{pid: ^pid, reason: :normal}})
  end

  test "a drain with nothing in flight ends at once, and one that stops waiting counts the runs left",
       ctx do
    assert Memory.drain(60_000) == 0
    Admission.open()

    running = held(ctx.plan)
    ref = watch_telemetry([@drain ++ [:stop], @released])
    assert Memory.drain(0) == 1
    assert_receive {[_, _, :drain, :stop], ^ref, %{left: 1}, _meta}

    send(running, :go)
    assert_receive {@released, ^ref, %{in_flight: _}, %{pid: ^running}}
    assert Admission.in_flight(:node) == 0
    refute_received {Admission, :drained}
  end

  test "a node opened again after a drain starts runs", ctx do
    assert Memory.drain(0) == 0
    assert {:error, :draining} = Memory.start(ctx.plan, %{})

    Admission.open()
    refute Admission.closed?()
    assert {:ok, _answer} = Memory.call(ctx.plan, %{})
  end
end
