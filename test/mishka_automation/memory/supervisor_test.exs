# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.SupervisorTest do
  @moduledoc """
  Memory runs' processes (#142, ADR 0017): one `rest_for_one` tree with the table owner first, so
  a Keeper that dies takes the runs in flight with it and every count starts again from zero; the
  run supervisors have no cap of their own.
  """
  # It kills the node's Keeper, whose tables every memory test reads.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.{Admission, Keeper}
  alias MishkaCmsCore.Settings

  @gate [:mishka_cms, :automation_memory, :gate, :changed]

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)
    site_id = create_site!().id
    {:ok, _on} = Settings.put(Memory.sites_key(), [site_id])

    # A fresh tree, so the restarts of one test never add up to the tree's limit in the next.
    on_exit(fn ->
      :ok = Supervisor.terminate_child(MishkaAutomation.Supervisor, Memory.Supervisor)
      {:ok, _tree} = Supervisor.restart_child(MishkaAutomation.Supervisor, Memory.Supervisor)
    end)

    %{site_id: site_id}
  end

  defp tries(site_id),
    do: plan!([%{"id" => "t", "type" => "test.memory_tries"}], [], site_id: site_id)

  test "a Keeper that dies ends the runs in flight, and the counts start again from zero", ctx do
    plan = tries(ctx.site_id)
    {:ok, %{pid: run}} = Memory.start(plan, %{"answer" => "hold", "pid" => self()})
    assert_receive {:tried, "t", 1, _key}
    assert Admission.in_flight(ctx.site_id) == 1

    keeper = Process.whereis(Keeper)
    runs = Process.whereis(MishkaAutomation.Memory.Runs)
    watched = Enum.map([keeper, runs, run], &Process.monitor/1)
    ref = watch_telemetry([@gate])

    Process.exit(keeper, :kill)

    for monitor <- watched, do: assert_receive({:DOWN, ^monitor, :process, _pid, _reason})
    assert_receive {@gate, ^ref, _measured, %{scope: :node, state: :open}}

    # The supervisor answers once it has started every child again.
    assert length(Supervisor.which_children(MishkaAutomation.Memory.Supervisor)) == 4

    assert Admission.in_flight(ctx.site_id) == 0
    assert Admission.in_flight(:node) == 0
    assert {:ok, _answer} = Memory.call(plan, %{"answer" => "ok"})
  end

  test "the run supervisors set no cap of their own" do
    for {_id, partition, _type, _modules} <-
          PartitionSupervisor.which_children(MishkaAutomation.Memory.Runs) do
      assert %{max_children: :infinity} = :sys.get_state(partition)
    end
  end
end
