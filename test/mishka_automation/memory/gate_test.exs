# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.GateTest do
  @moduledoc """
  A memory start reads one gate row of its site (#142, `MishkaAutomation.Memory.Gate`): built
  once, built again when an automation setting or the blocklist changes, refusing a plan whose
  step type the site blocks or whose Lua the site turned off; and the Keeper gives back each
  minute a place whose caller died before its run was written down.
  """
  # The gate rows, the places and the sites list are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.{Admission, Gate}
  alias MishkaCmsCore.Settings

  @reconciled [:mishka_cms, :automation_memory, :admission, :reconciled]

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)
    site_id = create_site!().id
    {:ok, _on} = Settings.put(Memory.sites_key(), [site_id])
    gate_heard()
    %{site_id: site_id}
  end

  defp tries(site_id),
    do: plan!([%{"id" => "t", "type" => "test.memory_tries"}], [], site_id: site_id)

  test "a site's row is built once, and again when an automation setting changes", ctx do
    assert %{state: :on, at_once: at_once} = Gate.row(ctx.site_id)
    assert {_row, []} = queries_anywhere(fn -> Gate.row(ctx.site_id) end)

    {:ok, _three} = Settings.put("automation.memory.at_once", 3, site_id: ctx.site_id)
    gate_heard()
    assert %{at_once: 3} = Gate.row(ctx.site_id)
    assert at_once != 3

    {:ok, _off} = Settings.put(Memory.sites_key(), [])
    gate_heard()
    assert %{state: :off} = Gate.row(ctx.site_id)
    assert {:error, :off} = Memory.start(tries(ctx.site_id), %{})
  end

  test "a start with its row built reads no setting", ctx do
    plan = tries(ctx.site_id)
    assert {:ok, _warm} = Memory.call(plan, %{})

    reads = [{MishkaAutomation.Settings.Defaults, :_, :_}, {Settings, :get, :_}]
    for mfa <- reads, do: :erlang.trace_pattern(mfa, true, [:global])
    :erlang.trace(self(), true, [:call])

    {:ok, %{pid: pid}} = Memory.start(plan, %{})

    :erlang.trace(self(), false, [:call])
    for mfa <- reads, do: :erlang.trace_pattern(mfa, false, [:global])

    refute_received {:trace, _caller, :call, _read}
    gone = Process.monitor(pid)
    assert_receive {:DOWN, ^gone, :process, ^pid, _normal}
  end

  test "a step type the site blocks refuses the start, and lifting the rule lets it run", ctx do
    plan = tries(ctx.site_id)
    assert {:ok, _answer} = Memory.call(plan, %{})

    rule =
      MishkaAutomation.BlockRule
      |> Ash.Changeset.for_create(:create, %{pattern: "test.*", why: "Not here."},
        tenant: ctx.site_id,
        authorize?: false
      )
      |> Ash.create!()

    gate_heard()
    assert {:error, :blocked} = Memory.start(plan, %{})

    :ok = Ash.destroy!(rule, authorize?: false)
    gate_heard()
    assert {:ok, _answer} = Memory.call(plan, %{})
  end

  test "a step type the site turned off refuses the start", ctx do
    plan = tries(ctx.site_id)
    assert {:ok, _answer} = Memory.call(plan, %{})

    MishkaAutomation.StepTypeSwitch
    |> Ash.Changeset.for_create(:turn_off, %{key: "test.memory_tries", reason: "Not now."},
      tenant: ctx.site_id,
      authorize?: false
    )
    |> Ash.create!()

    gate_heard()
    assert {:error, :blocked} = Memory.start(plan, %{})
  end

  test "a plan with a Lua script is refused on a site that turned Lua off", ctx do
    plan =
      plan!([%{"id" => "s", "type" => "script.lua", "settings" => %{"code" => "return 1"}}], [],
        site_id: ctx.site_id
      )

    assert {:ok, %{output: %{"result" => 1}}} = Memory.call(plan, %{})
    {:ok, _off} = Settings.put(MishkaAutomation.Script.enabled_key(), false, site_id: ctx.site_id)
    gate_heard()
    assert {:error, :blocked} = Memory.start(plan, %{})
  end

  test "a place whose caller died before its run was written down is given back", ctx do
    ref = watch_telemetry([@reconciled])
    site_id = ctx.site_id
    gate = Gate.row(site_id)
    node_before = Admission.in_flight(:node)
    workflow_id = Ecto.UUID.generate()
    parent = self()

    caller =
      spawn(fn ->
        {:ok, _note, []} = Admission.enter(site_id, {workflow_id, nil}, gate)
        send(parent, :taken)

        receive do
          :never -> :ok
        end
      end)

    assert_receive :taken
    assert Admission.in_flight(site_id) == 1
    assert Admission.reconcile() == 0

    gone = Process.monitor(caller)
    Process.exit(caller, :kill)
    assert_receive {:DOWN, ^gone, :process, ^caller, :killed}

    assert Admission.reconcile() == 1
    assert_receive {@reconciled, ^ref, %{drift: 1}, %{sites: %{^site_id => 1}}}
    assert Admission.in_flight(site_id) == 0
    assert Admission.in_flight({:workflow, workflow_id}) == 0
    assert Admission.in_flight(:node) == node_before
    assert Admission.reconcile() == 0
  end
end
