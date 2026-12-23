# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.ClusterTest do
  @moduledoc """
  The caps of memory runs hold for the whole cluster (#159, `MishkaAutomation.Memory.Cluster`):
  two real nodes admit no more than one cap together, wherever the starts land, a start in a
  node's own part asks no other node, and a node that goes down takes no place with it.
  """
  # The step types plugged in are the suite node's, and it builds the plans.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Memory.Cluster
  alias MishkaAutomation.Test.MemoryNode

  doctest Cluster, only: [part: 4]

  # The two nodes are the whole module's; each test has a site of its own on them.
  setup_all do
    pair()
  end

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)
    plan = plan!([%{"id" => "t", "type" => "test.memory_tries"}], [])
    %{plan: plan, site: plan.site_id, flow: {:workflow, plan.workflow_id}}
  end

  defp pair do
    [one, two] = MemoryNode.start([:one, :two])
    MemoryNode.join(one, two)
    %{one: one, two: two}
  end

  defp gates(ctx, limits),
    do: for(node <- [ctx.one, ctx.two], do: MemoryNode.call(node, :gate, [ctx.site, limits]))

  defp hold(node, plan, count, opts \\ []), do: MemoryNode.call(node, :hold, [plan, count, opts])
  defp here(node, key), do: MemoryNode.call(node, :admission, [:in_flight, [key]])
  defp running(held), do: Enum.filter(held, &is_pid/1)

  test "a site's cap is one for both nodes, wherever its starts land", ctx do
    gates(ctx, %{at_once: 4})

    held = hold(ctx.one, ctx.plan, 6)
    assert [_a, _b, _c, _d] = running(held)
    assert held -- running(held) == [:site_limit, :site_limit]
    assert hold(ctx.two, ctx.plan, 1) == [:site_limit]

    # Two of the four are the other node's places: they are free there again as the runs end.
    assert {here(ctx.one, ctx.site), here(ctx.two, ctx.site)} == {2, 2}
    MemoryNode.call(ctx.one, :let_go, [running(held)])
    MemoryNode.call(ctx.two, :settled, [ctx.site, 0])
    assert here(ctx.one, ctx.site) == 0

    MemoryNode.call(ctx.two, :admission, [:drop_known, []])
    assert [_a, _b, _c, _d] = ctx.two |> hold(ctx.plan, 5) |> running()
  end

  test "a workflow that may run once at a time runs once on both nodes, on either", ctx do
    gates(ctx, %{})

    for {first, second} <- [{ctx.one, ctx.two}, {ctx.two, ctx.one}] do
      assert [pid] = hold(first, ctx.plan, 1, at_once: 1)
      assert is_pid(pid)
      assert hold(second, ctx.plan, 1, at_once: 1) == [:workflow_limit]

      MemoryNode.call(first, :let_go, [[pid]])
      for node <- [ctx.one, ctx.two], do: MemoryNode.call(node, :settled, [ctx.flow, 0])
      for node <- [ctx.one, ctx.two], do: MemoryNode.call(node, :admission, [:drop_known, []])
    end
  end

  test "starts in a node's own part ask nothing of the other", ctx do
    gates(ctx, %{at_once: 10})
    assert [_a, _b, _c, _d, _e] = ctx.one |> hold(ctx.plan, 5) |> running()
    assert here(ctx.two, ctx.site) == 0
    assert here(ctx.one, ctx.site) == 5
  end

  test "asked by both at the same moment, exactly the cap is given", ctx do
    for {kind, cap} <- [rate: 51, calls: 1, rate: 200, calls: 7] do
      later = System.system_time(:second) + 3_600
      key = {kind, Ecto.UUID.generate(), later}

      asked =
        for node <- [ctx.one, ctx.two],
            do: Task.async(fn -> MemoryNode.call(node, :race, [key, cap, ctx.site, 150]) end)

      assert asked |> Task.await_many(30_000) |> Enum.sum() == cap
    end
  end

  test "a node that goes down gives back what it borrowed, and leaves its part to the other",
       ctx do
    ctx = Map.merge(ctx, pair())
    gates(ctx, %{at_once: 4})
    assert [_a, _b, _c, _d] = ctx.two |> hold(ctx.plan, 4) |> running()
    assert here(ctx.one, ctx.site) == 2

    alone = Task.async(fn -> MemoryNode.call(ctx.one, :members, [1]) end)
    MemoryNode.stop(ctx.two)
    assert Task.await(alone) == [ctx.one.node]
    MemoryNode.call(ctx.one, :settled, [ctx.site, 0])

    held = hold(ctx.one, ctx.plan, 5)
    assert [_a, _b, _c, _d] = running(held)
    assert List.last(held) == :site_limit
  end

  test "a place lent whose answer was lost is free again once its borrower is asked", ctx do
    gates(ctx, %{at_once: 4})
    assert [_a, _b, _c] = ctx.two |> hold(ctx.plan, 3) |> running()

    lost = [{:site, ctx.site}, 4, ctx.site, ctx.two.node, make_ref()]
    assert MemoryNode.call(ctx.one, :admission, [:lend, lost])
    assert here(ctx.one, ctx.site) == 2

    # The run that goes on keeps its place; only the one nobody holds comes back.
    MemoryNode.call(ctx.one, :admission, [:settle, [0]])
    assert here(ctx.one, ctx.site) == 1
  end
end
