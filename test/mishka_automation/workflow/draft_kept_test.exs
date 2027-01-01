# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.DraftKeptTest do
  @moduledoc """
  A change of one part of a workflow's draft (its level, its memory limits) keeps what the builder
  saved after the workflow was read, and meets the level the workflow has now
  (`MishkaAutomation.Resources.Changes.Draft.put_newest/3`).
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Scope

  setup do
    %{site: site, admin: admin, workflow: workflow} = live_workflow()
    %{site: site, admin: admin, workflow: workflow}
  end

  # The workflow as a page read it at `level`, before the builder renamed its first step.
  defp read_before_a_save!(ctx, level) do
    read = at_level!(ctx.workflow, level)
    renamed = put_in(read.draft, ["steps", Access.at(0), "name"], "Renamed meanwhile")
    {:ok, saved} = Scope.update(read, :save_draft, %{draft: renamed}, ctx.admin)
    assert step(saved) == "Renamed meanwhile"
    read
  end

  defp step(%{draft: %{"steps" => [%{"name" => name} | _rest]}}), do: name

  defp kept?(ctx, level) do
    now = MishkaAutomation.get_workflow!(ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)
    assert step(now) == "Renamed meanwhile"
    assert {now.level, now.draft["limits"]["level"]} == {level, level}
    now
  end

  defp until, do: DateTime.add(DateTime.utc_now(), 5, :day)

  test "a level lowered keeps the builder's newer draft", ctx do
    read = read_before_a_save!(ctx, 3)

    assert {:ok, %{level: 1}} =
             Scope.update(read, :lower_level, %{level: 1, reason: "Quiet"}, ctx.admin)

    kept?(ctx, 1)
  end

  test "a level raised keeps it", ctx do
    read = read_before_a_save!(ctx, 2)
    params = %{level: 3, until: until(), anyway: "The launch needs it."}
    assert {:ok, %{level: 3}} = Scope.update(read, :raise_level, params, ctx.admin)
    kept?(ctx, 3)
  end

  test "a raise taken back keeps it", ctx do
    read = read_before_a_save!(ctx, 3)
    assert {:ok, %{level: 2}} = Scope.update(read, :undo_raise, %{level: 2}, ctx.admin)
    kept?(ctx, 2)
  end

  test "a level that drops by itself keeps it", ctx do
    read = read_before_a_save!(ctx, 3)

    {:ok, %{level: 2}} =
      read
      |> Ash.Changeset.for_update(:drop_for_failures, %{failed: 3},
        authorize?: false,
        tenant: ctx.site.id
      )
      |> Ash.update()

    kept?(ctx, 2)
  end

  test "the switch of its memory limits keeps it, and the limits saved meanwhile", ctx do
    read = read_before_a_save!(ctx, 2)
    other = %{limits: %{keep_failures: 7, keep_failure_input: true}}
    {:ok, _limits} = Scope.update(read, :control_memory, other, ctx.admin)

    {:ok, _limits} =
      Scope.update(read, :control_memory, %{limits: %{keep_failure_input: false}}, ctx.admin)

    now = kept?(ctx, 2)

    assert %{"keep_failures" => 7, "keep_failure_input" => false} =
             now.draft["limits"]["memory"]
  end

  test "a level that moved meanwhile is the one a change meets: none gives a level back", ctx do
    read = at_level!(ctx.workflow, 3)
    {:ok, %{level: 1}} = Scope.update(read, :lower_level, %{level: 1, reason: "Quiet"}, ctx.admin)

    assert {:ok, %{level: 1}} =
             Scope.update(read, :lower_level, %{level: 2, reason: "Quiet"}, ctx.admin)

    assert {:error, _moved} = Scope.update(read, :undo_raise, %{level: 2}, ctx.admin)

    params = %{level: 4, until: until(), anyway: "The launch needs it."}
    assert {:error, error} = Scope.update(read, :raise_level, params, ctx.admin)

    assert unmarked(Exception.message(error)) =~
             "A level goes up one step at a time, from 1 to 2."

    now = MishkaAutomation.get_workflow!(read.id, actor: ctx.admin, tenant: ctx.site.id)
    assert {now.level, now.draft["limits"]["level"]} == {1, 1}
  end

  test "a draft saved from before its level dropped does not bring the level back", ctx do
    read = at_level!(ctx.workflow, 3)
    {:ok, %{level: 1}} = Scope.update(read, :lower_level, %{level: 1, reason: "Quiet"}, ctx.admin)
    {:ok, _saved} = Scope.update(read, :save_draft, %{draft: read.draft}, ctx.admin)

    {:ok, _named} = Scope.update(read, :update_settings, %{name: "Monday digest"}, ctx.admin)

    now = MishkaAutomation.get_workflow!(read.id, actor: ctx.admin, tenant: ctx.site.id)
    assert {now.name, now.level, now.draft["limits"]["level"]} == {"Monday digest", 1, 1}
  end
end
