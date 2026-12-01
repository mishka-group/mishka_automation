# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.BranchRowsTest do
  use MishkaAutomation.DataCase, async: true

  alias MishkaAutomation.{Branch, StepRun}

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Rows"}, actor: admin, tenant: site.id)

    draft = %{
      "meta" => %{"name" => "Rows"},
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
    %{site: site, admin: admin, run: run}
  end

  defp engine(ctx), do: [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}]

  defp gate!(ctx, opts) do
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
        branches_total: 2,
        branches_needed: 2,
        window: 1,
        on_failure: "fail"
      },
      opts
    )
    |> Ash.create(upsert?: true, upsert_identity: :one_per_execution)
  end

  defp branches!(ctx, gate, opts) do
    for index <- 0..1 do
      %{
        run_id: ctx.run.id,
        gate_id: gate.id,
        index: index,
        key: "#{index}",
        scope: "#{ctx.run.id}:g1:#{index}",
        item: %{"value" => index},
        current_step_id: "get",
        state: if(index == 0, do: :ready, else: :pending)
      }
    end
    |> Ash.bulk_create(
      Branch,
      :open,
      Keyword.merge(opts,
        return_records?: true,
        return_errors?: true,
        upsert?: true,
        upsert_identity: :one_per_index,
        upsert_fields: []
      )
    )
  end

  test "a gate and its branches opened twice add nothing", ctx do
    {:ok, gate} = gate!(ctx, engine(ctx))
    assert gate.state == :waiting
    assert {gate.branches_total, gate.window, gate.join, gate.on_failure} == {2, 1, "all", "fail"}
    assert {:ok, %{id: same}} = gate!(ctx, engine(ctx))
    assert same == gate.id

    assert %{status: :success, records: first} = branches!(ctx, gate, engine(ctx))
    assert %{status: :success, records: again} = branches!(ctx, gate, engine(ctx))
    assert Enum.map(again, & &1.id) |> Enum.sort() == Enum.map(first, & &1.id) |> Enum.sort()

    assert [%{state: :ready}, %{state: :pending}] =
             MishkaAutomation.list_branches_of_gate!(gate.id,
               actor: ctx.admin,
               tenant: ctx.site.id
             )
  end

  test "a person opens no gate and no branch, even holding all of Automation", ctx do
    person = [actor: ctx.admin, tenant: ctx.site.id]
    assert {:error, %Ash.Error.Forbidden{}} = gate!(ctx, person)

    {:ok, gate} = gate!(ctx, engine(ctx))
    assert %{status: :error} = branches!(ctx, gate, person)

    assert {:ok, []} =
             Branch |> Ash.Query.for_read(:engine_read, %{}, actor: ctx.admin) |> Ash.read()
  end

  test "a site user reads only its own site's branches", ctx do
    {:ok, gate} = gate!(ctx, engine(ctx))
    %{status: :success} = branches!(ctx, gate, engine(ctx))

    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert [_, _] = MishkaAutomation.list_branches!(actor: ctx.admin, tenant: ctx.site.id)
    assert [] = MishkaAutomation.list_branches!(actor: stranger, tenant: other.id)

    assert {:ok, []} = MishkaAutomation.list_branches(actor: stranger, tenant: ctx.site.id)
  end
end
