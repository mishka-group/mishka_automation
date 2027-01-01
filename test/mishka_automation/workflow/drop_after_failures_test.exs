# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.DropAfterFailuresTest do
  @moduledoc """
  A level drops one by itself after the site's count of runs in a row ended failed at it
  (`MishkaAutomation.Resources.Actions.DropAfterFailures`, 3 unless the Autonomy levels plugin's
  settings say another): the ledger keeps the drop as a person's lower, made by nobody; a run that
  finished well breaks the row, a cancelled one counts for neither side, and after a drop the row
  starts again. Level 1 stays.
  """
  # The test step type is plugged into the node's `automation:steps` event.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.LevelChange
  alias MishkaAutomation.Resources.Actions.DropAfterFailures
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Workflow.Trust

  setup :automation_site

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    MishkaAutomation.Test.Work.reset()
  end

  defp workflow!(ctx, level) do
    draft = %{
      "meta" => %{"name" => "Nightly digest"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "a", "name" => "a"}],
      "steps" => [
        %{
          "id" => "a",
          "group" => "a",
          "type" => "test.work",
          "name" => "Work a",
          "retry" => %{"max_attempts" => 1}
        }
      ]
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(level)
  end

  # Runs of `workflow` one after the other, each ended as `line` says: `?r` failed, `?g`
  # succeeded, `?x` cancelled before it ran.
  defp ran!(ctx, workflow, line) do
    for letter <- String.to_charlist(line) do
      input = if letter == ?r, do: %{"fail_steps" => ["a"]}, else: %{}
      run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))

      if letter == ?x do
        run
        |> Ash.Changeset.for_update(:cancel, %{}, opts(ctx))
        |> Ash.update!()
      end

      drain()
    end

    MishkaAutomation.get_workflow!(workflow.id, opts(ctx))
  end

  # The end of a run of `workflow`, heard (again) by the action itself.
  defp ended!(ctx, workflow) do
    :ok =
      MishkaAutomation.Workflow
      |> Ash.ActionInput.for_action(
        :drop_after_failures,
        %{
          signal: %{
            signal_id: Ash.UUIDv7.generate(),
            run_id: Ash.UUID.generate(),
            workflow_id: workflow.id
          }
        },
        authorize?: false,
        tenant: ctx.site.id
      )
      |> Ash.run_action()
  end

  defp drops(ctx, workflow) do
    LevelChange
    |> Ash.Query.filter(workflow_id == ^workflow.id and kind == :dropped)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "three failed runs in a row drop it one level, kept in the ledger as made by nobody",
       ctx do
    ref = watch_telemetry([DropAfterFailures.dropped_event()])
    workflow = workflow!(ctx, 3)

    assert ran!(ctx, workflow, "rr").level == 3
    refute_received {_event, ^ref, _measurements, _meta}

    dropped = ran!(ctx, workflow, "r")
    assert dropped.level == 2
    assert unmarked(dropped.level_reason) == "By itself: 3 runs in a row failed."

    assert [entry] = drops(ctx, workflow)
    assert {entry.from, entry.level, entry.by_id} == {3, 2, nil}
    assert unmarked(entry.reason) == "By itself: 3 runs in a row failed."

    workflow_id = workflow.id

    assert_received {_event, ^ref, %{count: 1}, %{workflow_id: ^workflow_id, from: 3, failed: 3}}
  end

  test "the same end heard again drops it no further", ctx do
    workflow = workflow!(ctx, 3)
    assert ran!(ctx, workflow, "rrr").level == 2

    for _again <- 1..2, do: ended!(ctx, workflow)

    assert MishkaAutomation.get_workflow!(workflow.id, opts(ctx)).level == 2
    assert [_one] = drops(ctx, workflow)
  end

  test "a run that finished well breaks the row; a cancelled one counts for neither side", ctx do
    workflow = workflow!(ctx, 3)

    assert ran!(ctx, workflow, "rrgr").level == 3
    assert ran!(ctx, workflow, "rxr").level == 2
  end

  test "after a drop the row starts again, and level 1 stays", ctx do
    workflow = workflow!(ctx, 2)

    assert ran!(ctx, workflow, "rrr").level == 1
    assert ran!(ctx, workflow, "rrr").level == 1
    assert [_one] = drops(ctx, workflow)

    other = workflow!(ctx, 3)
    assert ran!(ctx, other, "rrr").level == 2
    assert ran!(ctx, other, "rr").level == 2
    assert ran!(ctx, other, "r").level == 1
  end

  test "the site's own count from the Autonomy levels plugin's settings decides", ctx do
    {:ok, _saved} =
      StandIns.save_plugin_settings(ctx.admin, ctx.site.id, "mishka_automation_trust", %{
        "runs" => "40",
        "clean" => "50",
        "drop" => "2",
        "drop_checks" => "3",
        "spread_days" => "5",
        "window_days" => "7",
        "request_days" => "14",
        "checks_3" => "scope,failures"
      })

    assert %{runs: 40, in_a_row: 40, days: 7, drop_after: 2, spread_days: 5, request_days: 14} =
             rule = Trust.rule(ctx.site.id)

    assert rule.checks == %{
             2 => ["scope"],
             3 => ["scope", "failures"],
             4 => ["scope", "failures", "silent", "undo", "expiry"]
           }

    assert Trust.rule(nil) ==
             Trust.defaults() |> Map.delete(:window_days) |> Map.put(:days, 7)

    assert Trust.defaults().drop_after == 3

    workflow = workflow!(ctx, 3)
    assert ran!(ctx, workflow, "rr").level == 2
  end

  describe "a workflow with its own rule" do
    defp own!(ctx, workflow, drop_after) do
      rule = %{runs: 30, in_a_row: 20, drop_after: drop_after, drop_checks: 3}
      why = %{rule: rule, reason: "It is watched"}
      {:ok, set} = MishkaAutomation.Scope.update(workflow, :set_trust_rule, why, ctx.admin)
      set
    end

    test "drops after its own count, sooner or later than the site says", ctx do
      quick = own!(ctx, workflow!(ctx, 3), 1)
      assert ran!(ctx, quick, "g").level == 3
      assert ran!(ctx, quick, "r").level == 2
      assert [%{evidence: evidence}] = drops(ctx, quick)
      refute evidence["rule"]

      slow = own!(ctx, workflow!(ctx, 3), 5)
      assert ran!(ctx, slow, "rrrr").level == 3
      assert ran!(ctx, slow, "r").level == 2
    end

    test "a run that ended well costs one read, a failed one reads its rule too", ctx do
      workflow = own!(ctx, workflow!(ctx, 3), 5)
      ran!(ctx, workflow, "g")
      assert reads(ctx, workflow) == ["mishka_automation_runs"]

      ran!(ctx, workflow, "r")
      assert reads(ctx, workflow) == ["mishka_automation_runs", "mishka_automation_workflows"]
    end

    defp reads(ctx, workflow) do
      {_done, sources} = queries(fn -> ended!(ctx, workflow) end)
      Enum.reject(sources, &is_nil/1)
    end
  end
end
