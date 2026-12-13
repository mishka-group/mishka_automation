# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.GroupLevelTest do
  @moduledoc """
  "Level for this group" (#155): a group's own level is what its steps' level gate takes when it
  is lower than the run's, inner groups too; one above the workflow's is refused in the builder
  and never loosens a step; the workflow's Trust tab names the groups that have one.
  """
  # The engine runs: its Jido processes share the sandbox.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Builder.{GroupSetup, Typed}
  alias MishkaAutomation.Test.Work
  alias MishkaAutomation.Wait
  alias MishkaAutomation.Workflow.Draft
  alias MishkaAutomationWeb.Workflow.Tabs.Trust

  setup :automation_site

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()
    :ok
  end

  defp work(id, group, fields),
    do:
      Map.merge(
        %{
          "id" => id,
          "group" => group,
          "type" => "test.work",
          "name" => "Do " <> id,
          "retry" => %{"max_attempts" => 1}
        },
        fields
      )

  defp draft(groups, steps) do
    %{
      "meta" => %{"name" => "Group level"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => steps,
      "pipes" => []
    }
  end

  defp run!(ctx, draft, level) do
    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx, ctx.admin))
      |> at_level!(level)

    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx, ctx.admin))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx, ctx.admin))
  end

  defp cards(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  test "a step takes the lowest level of the groups it sits in, an inner group's too" do
    groups = [
      %{"key" => "outer", "name" => "Outer", "level" => 1},
      %{"key" => "inner", "name" => "Inner", "parent" => "outer"},
      %{"key" => "free", "name" => "Free"}
    ]

    steps = [
      work("a", "outer", %{}),
      work("b", "inner", %{}),
      work("c", "free", %{})
    ]

    {:ok, compiled} =
      Draft.compile(
        Map.put(draft(groups, steps), "pipes", [%{"from" => "outer", "to" => "free"}])
      )

    levels = Map.new(compiled["steps"], &{&1["id"], &1["level"]})
    assert {levels["a"], levels["b"], levels["c"]} == {1, 1, nil}
  end

  test "an undoable step that runs alone at level 2 waits for a person in a level 1 group", ctx do
    alone =
      run!(
        ctx,
        draft([%{"key" => "w", "name" => "W"}], [work("w", "w", %{"effect" => "undoable"})]),
        2
      )

    assert alone.state == :succeeded
    assert cards(ctx, alone) == []

    held =
      run!(
        ctx,
        draft([%{"key" => "w", "name" => "W", "level" => 1}], [
          work("w", "w", %{"effect" => "undoable"})
        ]),
        2
      )

    assert held.state == :waiting
    assert [%{purpose: :level_gate}] = cards(ctx, held)
  end

  test "a group's level above the workflow's never loosens its steps", ctx do
    run =
      run!(
        ctx,
        draft([%{"key" => "w", "name" => "W", "level" => 4}], [
          work("w", "w", %{"effect" => "outside"})
        ]),
        2
      )

    assert run.state == :waiting
    assert [%{purpose: :level_gate}] = cards(ctx, run)
  end

  test "Level for this group offers the workflow's level and those below it, never above" do
    state = %{defaults: %{workflow_level: 2}}

    assert Enum.map(GroupSetup.levels(state), fn {label, value} -> {unmarked(label), value} end) ==
             [
               {"Same as the workflow (2)", ""},
               {"Level 1", "1"},
               {"Level 2", "2"}
             ]

    assert Typed.ops(GroupSetup, "w", %{"level" => "1"}, state.defaults)
           |> Enum.any?(&(&1["path"] == ["level"] and &1["value"] == 1))

    refute Typed.ops(GroupSetup, "w", %{"level" => "3"}, state.defaults)
           |> Enum.any?(&(&1["path"] == ["level"]))

    assert Typed.ops(GroupSetup, "w", %{"level" => ""}, state.defaults)
           |> Enum.any?(&(&1["path"] == ["level"] and is_nil(&1["value"])))
  end

  test "the Trust tab names the groups with their own level, at the level their steps run at" do
    workflow = %{
      level: 2,
      draft: %{
        "groups" => [
          %{"key" => "a", "name" => "Review", "level" => 1},
          %{"key" => "b", "name" => "Send"},
          %{"key" => "c", "name" => "Publish", "level" => 3}
        ]
      }
    }

    assert Trust.group_levels(workflow) == [{"Review", 1}, {"Publish", 2}]
  end
end
