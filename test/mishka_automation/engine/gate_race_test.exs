# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.GateRaceTest do
  @moduledoc """
  Many branches end at the same moment, each in its own transaction on its own connection: the
  sandbox is off for this module, so the gate's row lock is real. Run with
  `--repeat-until-failure 300`.
  """
  use ExUnit.Case, async: false

  import MishkaCmsCore.Test.Factory

  alias MishkaAutomation.{Branch, Repo, StepRun}

  @n 8

  setup_all do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)

    on_exit(fn ->
      Repo.query!("DELETE FROM oban_jobs WHERE queue LIKE 'automation%'")
      # the permission the factory made is global; the sandboxed tests make their own
      Repo.query!("DELETE FROM user_permissions")
      Repo.query!("DELETE FROM permissions")
      Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    end)

    :ok
  end

  setup do
    # committed rows outlive the run, so names must not repeat across runs
    u = "#{System.os_time(:microsecond)}#{System.unique_integer([:positive])}"
    site = create_site!(host: "race#{u}.example.com", name: "Race #{u}")

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: site.id,
        email: "race#{u}@example.com"
      )

    project = MishkaAutomation.create_project!(%{name: "Race"}, actor: admin, tenant: site.id)

    on_exit(fn ->
      id = Ecto.UUID.dump!(site.id)

      Repo.query!(
        "DELETE FROM user_permissions WHERE user_id IN (SELECT id FROM users WHERE site_id = $1)",
        [id]
      )

      Repo.query!("DELETE FROM users WHERE site_id = $1", [id])
      Repo.query!("DELETE FROM sites WHERE id = $1", [id])
    end)

    draft = %{
      "meta" => %{"name" => "Race"},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => "main",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 60}
        }
      ]
    }

    workflow =
      %{project_id: project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(actor: admin, tenant: site.id)
      |> MishkaAutomation.publish_workflow!(actor: admin, tenant: site.id)

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, actor: admin, tenant: site.id)
    engine = [tenant: site.id, context: %{private: %{ash_oban?: true}}]

    run
    |> Ash.Changeset.for_update(:progress, %{current_step_id: "join"}, engine)
    |> Ash.update!()

    Repo.query!("UPDATE mishka_automation_runs SET state = 'waiting' WHERE id = $1", [
      Ecto.UUID.dump!(run.id)
    ])

    test = self()
    handler = "gate-race-#{inspect(test)}"

    :telemetry.attach_many(
      handler,
      [[:mishka_cms, :automation_gate, :closed], [:ash, :signal, :emitted]],
      fn event, _measurements, metadata, _ -> send(test, {event, metadata}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    %{site: site, admin: admin, run: run, engine: engine}
  end

  defp open!(ctx, needed, on_failure) do
    gate =
      StepRun
      |> Ash.Changeset.for_create(
        :open_gate,
        %{
          run_id: ctx.run.id,
          step_id: "each",
          type: "for_each",
          visit: 1,
          key: "#{ctx.run.id}:each:1",
          execution_id: "#{ctx.run.id}:each:1:1",
          join_step_id: "join",
          branches_total: @n,
          branches_needed: needed,
          join: if(needed < @n, do: "count", else: "all"),
          window: @n,
          on_failure: on_failure
        },
        ctx.engine
      )
      |> Ash.create!()

    %{records: branches} =
      0..(@n - 1)
      |> Enum.map(
        &%{
          run_id: ctx.run.id,
          gate_id: gate.id,
          index: &1,
          key: "#{&1}",
          scope: "#{ctx.run.id}:g1:#{&1}",
          current_step_id: "get",
          state: :running
        }
      )
      |> Ash.bulk_create(
        Branch,
        :open,
        Keyword.merge(ctx.engine, return_records?: true, return_errors?: true)
      )

    {gate, Enum.sort_by(branches, & &1.index)}
  end

  defp finish_all(ctx, branches, state) do
    branches
    |> Enum.map(fn branch ->
      Task.async(fn ->
        branch
        |> Ash.Changeset.for_update(:finish, %{state: state.(branch)}, ctx.engine)
        |> Ash.update()
      end)
    end)
    |> Task.await_many(15_000)
  end

  defp gate(ctx, gate), do: Ash.get!(StepRun, gate.id, ctx.engine)
  defp run(ctx), do: Ash.get!(MishkaAutomation.Run, ctx.run.id, ctx.engine)

  defp closes do
    receive do
      {[:mishka_cms, :automation_gate, :closed], meta} -> [meta | closes()]
    after
      0 -> []
    end
  end

  test "#{@n} branches end at once: the gate counts every one, closes once and wakes the run once",
       ctx do
    {gate, branches} = open!(ctx, @n, "fail")
    results = finish_all(ctx, branches, fn _ -> :succeeded end)

    assert Enum.all?(results, &match?({:ok, %{state: :succeeded}}, &1))
    gate = gate(ctx, gate)
    assert {gate.branches_ok, gate.branches_failed, gate.closed_as} == {@n, 0, :succeeded}
    assert [%{closed_as: :succeeded}] = closes()
    assert run(ctx).state == :running
    assert run(ctx).data["resume"]["payload"] == %{"gate_id" => gate.id}
  end

  for {name, needed, on_failure, state, closed_as, ended} <- [
        {"a count of 2", 2, "fail", :succeeded, :succeeded, 2},
        {"the fail rule", @n, "fail", :failed, :failed, 1}
      ] do
    test "#{name} closes the gate early while the rest end: no deadlock, the late ones are refused as stale",
         ctx do
      {gate, branches} = open!(ctx, unquote(needed), unquote(on_failure))
      results = finish_all(ctx, branches, fn _ -> unquote(state) end)

      {ended, refused} = Enum.split_with(results, &match?({:ok, _}, &1))
      assert length(ended) == unquote(ended)

      for {:error, error} <- refused do
        assert %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{} | _]} = error
      end

      gate = gate(ctx, gate)
      assert gate.closed_as == unquote(closed_as)
      assert gate.branches_ok + gate.branches_failed == length(ended)
      assert [%{closed_as: unquote(closed_as)}] = closes()

      states =
        ctx
        |> then(&MishkaAutomation.list_branches_of_gate!(gate.id, &1.engine))
        |> Enum.map(& &1.state)

      assert Enum.count(states, &(&1 == :skipped)) == length(refused)
      assert run(ctx).state == :running
    end
  end

  # An outer gate of 2 branches, each waiting at its own join for an inner gate of @n branches.
  defp nested!(ctx) do
    {outer, parents} =
      open!(ctx, 2, "fail") |> then(fn {gate, branches} -> {gate, Enum.take(branches, 2)} end)

    for parent <- parents do
      Repo.query!(
        "UPDATE mishka_automation_branches SET state = 'waiting', current_step_id = 'inner_join' WHERE id = $1",
        [
          Ecto.UUID.dump!(parent.id)
        ]
      )

      gate =
        StepRun
        |> Ash.Changeset.for_create(
          :open_gate,
          %{
            run_id: ctx.run.id,
            branch_id: parent.id,
            step_id: "inner",
            type: "for_each",
            visit: 1,
            key: "#{parent.scope}:inner:1",
            execution_id: "#{parent.scope}:inner:1:1",
            join_step_id: "inner_join",
            branches_total: @n,
            branches_needed: 2,
            join: "count",
            window: @n,
            on_failure: "fail"
          },
          ctx.engine
        )
        |> Ash.create!()

      %{records: children} =
        0..(@n - 1)
        |> Enum.map(
          &%{
            run_id: ctx.run.id,
            gate_id: gate.id,
            parent_id: parent.id,
            depth: 2,
            index: &1,
            key: "#{&1}",
            scope: "#{parent.scope}:g1:#{&1}",
            current_step_id: "get",
            state: :running
          }
        )
        |> Ash.bulk_create(
          MishkaAutomation.Branch,
          :open,
          Keyword.merge(ctx.engine, return_records?: true, return_errors?: true)
        )

      {parent, gate, children}
    end
    |> then(&{outer, &1})
  end

  test "nested gates: #{2 * @n} inner branches end at once, each inner gate closes once and wakes its parent, no deadlock",
       ctx do
    {_outer, levels} = nested!(ctx)
    children = Enum.flat_map(levels, fn {_parent, _gate, children} -> children end)
    results = finish_all(ctx, children, fn _ -> :succeeded end)

    for {:error, error} <- results do
      assert %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{} | _]} = error
    end

    assert Enum.count(results, &match?({:ok, _}, &1)) == 4
    assert [_, _] = closes()

    for {parent, gate, _children} <- levels do
      assert gate(ctx, gate).closed_as == :succeeded
      assert Ash.get!(MishkaAutomation.Branch, parent.id, ctx.engine).state == :ready
    end
  end

  test "a cancel arriving while the last branches close the gate: no deadlock, the run stays cancelled",
       ctx do
    {gate, branches} = open!(ctx, @n, "fail")
    run = run(ctx)

    cancel =
      Task.async(fn ->
        run
        |> Ash.Changeset.for_update(:cancel, %{}, actor: ctx.admin, tenant: ctx.site.id)
        |> Ash.update()
      end)

    results = finish_all(ctx, branches, fn _ -> :succeeded end)
    assert {:ok, %{state: :cancelled}} = Task.await(cancel, 15_000)

    for {:error, error} <- results do
      refute Exception.message(error) =~ "deadlock"
      assert %Ash.Error.Invalid{} = error
    end

    assert run(ctx).state == :cancelled
    gate = gate(ctx, gate)
    assert gate.branches_ok + gate.branches_failed == Enum.count(results, &match?({:ok, _}, &1))
  end
end
