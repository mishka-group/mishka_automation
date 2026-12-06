# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.GateTest do
  use MishkaAutomation.DataCase, async: true

  import Ash.Signals.Test

  alias MishkaAutomation.{Branch, StepRun}

  alias MishkaAutomation.Engine.Signals
  alias MishkaAutomation.Resources.Changes.CloseGate

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Gate"}, actor: admin, tenant: site.id)

    draft = %{
      "meta" => %{"name" => "Gate"},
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

    # the run waits at its join, as the engine leaves it once a group is open
    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_runs SET state = 'waiting', current_step_id = 'join' WHERE id = $1",
      [Ecto.UUID.dump!(run.id)]
    )

    %{site: site, admin: admin, run: run, engine: engine(site)}
  end

  defp engine(site), do: [tenant: site.id, context: %{private: %{ash_oban?: true}}]

  defp open!(ctx, total, needed, window, on_failure) do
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
          branches_total: total,
          branches_needed: needed,
          join: if(needed < total, do: "count", else: "all"),
          window: window,
          on_failure: on_failure
        },
        ctx.engine
      )
      |> Ash.create!()

    %{records: branches} =
      0..(total - 1)
      |> Enum.map(
        &%{
          run_id: ctx.run.id,
          gate_id: gate.id,
          index: &1,
          key: "#{&1}",
          scope: "#{ctx.run.id}:g1:#{&1}",
          current_step_id: "get",
          state: if(&1 < window, do: :running, else: :pending)
        }
      )
      |> Ash.bulk_create(
        Branch,
        :open,
        Keyword.merge(ctx.engine, return_records?: true, return_errors?: true)
      )

    {gate, Enum.sort_by(branches, & &1.index)}
  end

  defp finish(ctx, branch, state) do
    branch
    |> Ash.Changeset.for_update(
      :finish,
      %{state: state, output: %{"i" => branch.index}},
      ctx.engine
    )
    |> Ash.update()
  end

  defp states(ctx, gate),
    do: gate.id |> MishkaAutomation.list_branches_of_gate!(ctx.engine) |> Enum.map(& &1.state)

  defp reload(ctx, gate), do: Ash.get!(StepRun, gate.id, ctx.engine)

  describe "how the gate decides, with the core rules" do
    for {on_failure, join, total, needed, ok, failed, now, closes} <- [
          {"fail", "all", 3, 3, 0, 1, true, :failed},
          {"fail", "all", 3, 3, 2, 0, false, nil},
          {"fail", "all", 3, 3, 3, 0, false, :succeeded},
          {"fail", "count", 5, 2, 2, 0, false, :succeeded},
          {"fail", "count", 5, 2, 1, 1, true, :failed},
          {"continue", "all", 3, 3, 2, 1, true, :succeeded},
          {"continue", "all", 3, 3, 1, 1, true, nil},
          {"continue", "count", 5, 2, 0, 3, true, nil},
          {"continue", "count", 5, 2, 2, 3, false, :succeeded},
          {"continue", "count", 5, 2, 1, 4, true, :succeeded}
        ] do
      test "#{on_failure}, #{join}: #{ok} ok and #{failed} failed of #{total}, #{needed} needed: #{inspect(closes)}" do
        gate = %{
          id: nil,
          site_id: nil,
          on_failure: unquote(on_failure),
          join: unquote(join),
          rule_options: %{},
          branches_total: unquote(total),
          branches_needed: unquote(needed),
          branches_ok: unquote(ok),
          branches_failed: unquote(failed)
        }

        assert CloseGate.decide(gate, unquote(now)) == unquote(closes)
      end
    end

    test "a rule no plugin offers any more falls back to all and fail, and says so" do
      ref =
        :telemetry_test.attach_event_handlers(self(), [
          [:mishka_cms, :automation_gate, :rule_missing]
        ])

      gate = %{
        id: "g",
        site_id: "s",
        on_failure: "gone.tolerate",
        join: "all",
        rule_options: %{},
        branches_total: 2,
        branches_needed: 2,
        branches_ok: 0,
        branches_failed: 1
      }

      assert CloseGate.decide(gate, true) == :failed

      assert_received {[:mishka_cms, :automation_gate, :rule_missing], ^ref, _,
                       %{key: "gone.tolerate"}}
    end
  end

  test "a branch's end is counted by its gate in its own transaction, and the last one wakes the run",
       ctx do
    {gate, [first, second]} = open!(ctx, 2, 2, 2, "fail")
    gate_id = gate.id

    assert {:ok, _} =
             assert_emits_signal(
               Signals,
               :branch_ended,
               %{gate_id: ^gate_id, ok: 1, failed: 0},
               fn ->
                 finish(ctx, first, :succeeded)
               end
             )

    assert {:ok, %{state: :succeeded}} =
             assert_emits_signal(Signals, :gate_closed, %{gate_id: ^gate_id}, fn ->
               finish(ctx, second, :succeeded)
             end)

    gate = reload(ctx, gate)
    assert {gate.branches_ok, gate.closed_as, gate.state} == {2, :succeeded, :succeeded}

    run = MishkaAutomation.get_run!(ctx.run.id, actor: ctx.admin, tenant: ctx.site.id)
    assert run.state == :running

    assert run.data["resume"] == %{
             "step_id" => "join",
             "visit" => 1,
             "payload" => %{"gate_id" => gate_id}
           }
  end

  test "a branch that ends twice is refused as stale and counted once", ctx do
    {gate, [branch, _other]} = open!(ctx, 2, 2, 2, "fail")
    assert {:ok, _} = finish(ctx, branch, :succeeded)

    assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{} | _]}} =
             finish(ctx, branch, :succeeded)

    assert reload(ctx, gate).branches_ok == 1
  end

  test "an end while the gate stays open frees a slot: the next pending branch starts", ctx do
    {gate, [first | _]} = open!(ctx, 3, 3, 1, "fail")
    assert states(ctx, gate) == [:running, :pending, :pending]
    gate_id = gate.id

    assert_emits_signal(Signals, :slot_freed, %{gate_id: ^gate_id}, fn ->
      finish(ctx, first, :succeeded)
    end)

    assert states(ctx, gate) == [:succeeded, :ready, :pending]
  end

  test "the first failure closes the gate under the fail rule: the open and pending branches are skipped",
       ctx do
    ref =
      :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_gate, :closed]])

    {gate, [first | _] = branches} = open!(ctx, 3, 3, 2, "fail")

    assert {:ok, %{state: :failed}} = finish(ctx, first, :failed)
    assert states(ctx, gate) == [:failed, :skipped, :skipped]
    assert {:error, _stale} = finish(ctx, Enum.at(branches, 1), :succeeded)

    gate_id = gate.id

    assert_received {[:mishka_cms, :automation_gate, :closed], ^ref, %{failed: 1},
                     %{gate_id: ^gate_id, closed_as: :failed}}
  end

  test "nobody but the engine ends, counts or closes", ctx do
    {gate, [branch, _]} = open!(ctx, 2, 2, 2, "fail")
    person = [actor: ctx.admin, tenant: ctx.site.id]

    assert {:error, %Ash.Error.Forbidden{}} =
             branch
             |> Ash.Changeset.for_update(:finish, %{state: :succeeded}, person)
             |> Ash.update()

    assert {:error, %Ash.Error.Forbidden{}} =
             gate
             |> Ash.Changeset.for_update(
               :close_gate,
               %{closed_as: :succeeded, closed_reason: :rule},
               person
             )
             |> Ash.update()

    assert {:error, %Ash.Error.Forbidden{}} =
             gate
             |> Ash.Changeset.for_update(:count_branch, %{ok: 1, failed: 0}, person)
             |> Ash.update()
  end
end
