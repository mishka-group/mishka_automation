# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.EndedOnTest do
  @moduledoc """
  A branch of a group that ends on an outcome nothing follows (`MishkaAutomation.Engine.EndedOn`,
  #266): the run keeps which branches or items did, with a count and the first few of many, in
  both lanes of a for-each, in a group inside a group, over a retry and a run started again, and
  with no query more than a run where every branch ended well.
  """
  # The step types are plugins on a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Test.Work

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.LookSteps)
    Work.reset()
  end

  setup :automation_site

  defp step(id, type, group),
    do: %{
      "id" => id,
      "type" => type,
      "name" => String.capitalize(id),
      "group" => group,
      "retry" => %{"max_attempts" => 1}
    }

  defp each(rules \\ %{}),
    do: %{
      "key" => "each",
      "name" => "Mails",
      "mode" => "for_each",
      "rules" => Map.merge(%{"items" => "input.items"}, rules)
    }

  defp together(rules \\ %{}),
    do: %{"key" => "all", "name" => "Checks", "mode" => "together", "rules" => rules}

  defp run!(ctx, groups, steps, input, pipes \\ []) do
    draft = %{
      "meta" => %{"name" => "Looks"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => steps,
      "pipes" => pipes
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    read(ctx, run)
  end

  defp read(ctx, run),
    do: MishkaAutomation.get_run!(run.id, opts(ctx) ++ [load: [:ended_on]])

  defp items(count, ends),
    do: for(n <- 0..(count - 1), do: %{"n" => n, "outcome" => Map.get(ends, n, "ok")})

  defp log(ctx, run),
    do: run.id |> MishkaAutomation.run_journal!(opts(ctx)) |> Enum.map(& &1.message)

  for lane <- ["auto", "item"] do
    test "of 120 items the count and the first three are kept, in the lane #{lane}", ctx do
      ends = %{110 => "capped", 2 => "capped", 70 => "empty", 9 => "empty", 11 => "capped"}
      steps = [step("look", "test.look", "each"), step("save", "test.work", "each")]
      run = run!(ctx, [each(%{"lane" => unquote(lane)})], steps, %{"items" => items(120, ends)})

      assert %{state: :succeeded, ended_on: nil, warned: true} = run

      assert run.data["branches_ended_on"] == %{
               "each__join" => %{
                 "count" => 5,
                 "total" => 120,
                 "first" => [
                   %{"key" => "2", "step" => "look", "outcome" => "capped"},
                   %{"key" => "9", "step" => "look", "outcome" => "empty"},
                   %{"key" => "11", "step" => "look", "outcome" => "capped"}
                 ]
               }
             }

      assert "Run finished with a warning" in log(ctx, run)
    end

    test "a last step of an item loses nothing on a good outcome, in the lane #{lane}", ctx do
      group = each(%{"lane" => unquote(lane)})
      run! = &run!(ctx, [group], [step("look", "test.look", "each")], %{"items" => items(3, &1)})

      well = run!.(%{1 => "empty"})
      assert %{state: :succeeded, warned: false} = well
      refute is_map_key(well.data, "branches_ended_on")
      assert "Run finished well" in log(ctx, well)

      assert %{"count" => 1, "first" => [%{"key" => "1", "outcome" => "capped"}]} =
               run!.(%{1 => "capped"}).data["branches_ended_on"]["each__join"]
    end

    test "it takes no query more than items that all end well, in the lane #{lane}", ctx do
      asked = fn ends ->
        {_run, sources} =
          queries(fn ->
            run!(
              ctx,
              [each(%{"lane" => unquote(lane)})],
              [step("look", "test.look", "each")],
              %{"items" => items(5, ends)}
            )
          end)

        Enum.frequencies(sources)
      end

      _first = asked.(%{})
      well = asked.(%{})
      marked = asked.(%{1 => "capped", 2 => "capped"})
      assert Enum.filter(marked, fn {table, count} -> count > Map.get(well, table, 0) end) == []
    end
  end

  test "an end the step names is no mark, in an item and in the run itself; a failure is one all the same",
       ctx do
    look = &Map.put(step("look", "test.look", &1), "ends_on", ["empty"])
    each = [look.("each"), step("save", "test.work", "each")]

    well = run!(ctx, [each()], each, %{"items" => items(3, %{1 => "empty"})})
    assert %{state: :succeeded, warned: false} = well
    refute is_map_key(well.data, "branches_ended_on")

    capped = run!(ctx, [each()], each, %{"items" => items(3, %{1 => "capped"})})
    assert %{"count" => 1} = capped.data["branches_ended_on"]["each__join"]

    main = %{"key" => "main", "name" => "Main"}
    plain = [look.("main"), step("save", "test.work", "main")]
    ends = &run!(ctx, [main], plain, %{"outcomes" => %{"look" => &1}})
    assert %{state: :succeeded, warned: false, ended_on: nil} = ends.("empty")
    assert %{state: :succeeded, warned: true} = ends.("capped")
  end

  test "a together group keeps each branch that ended so, and one inside it by its first end",
       ctx do
    groups = [
      together(),
      Map.merge(each(%{"lane" => "item"}), %{"parent" => "all", "place" => 0})
    ]

    steps = [
      step("deep", "test.look", "each"),
      step("one", "test.look", "all"),
      step("two", "test.look", "all")
    ]

    run =
      run!(ctx, groups, steps, %{
        "items" => items(4, %{1 => "capped", 3 => "capped"}),
        "outcomes" => %{"two" => "capped"}
      })

    assert %{state: :succeeded, warned: true} = run

    assert %{"all__join" => %{"count" => 2, "total" => 3, "first" => first}} =
             run.data["branches_ended_on"]

    assert first == [
             %{"key" => "each", "step" => "deep", "outcome" => "capped"},
             %{"key" => "two", "step" => "two", "outcome" => "capped"}
           ]
  end

  @tag :capture_log
  test "a retry of what failed keeps the marks of the branches it does not run again", ctx do
    group = each(%{"retry" => %{"times" => 1}, "lane" => "item"})
    ends = [%{"outcome" => "capped"}, %{"fail_once" => "b"}]
    steps = [step("look", "test.look", "each"), step("save", "test.work", "each")]
    run = run!(ctx, [group], steps, %{"items" => ends})

    assert run.state == :succeeded

    assert %{"count" => 1, "first" => [%{"key" => "0", "outcome" => "capped"}]} =
             run.data["branches_ended_on"]["each__join"]
  end

  @tag :capture_log
  test "a group that failed keeps no mark: its own failure says it", ctx do
    group = each(%{"retry" => %{"times" => 0, "then" => "carry_on"}})
    ends = [%{"outcome" => "capped"}, %{"fail" => true}]
    steps = [step("look", "test.look", "each"), step("save", "test.work", "each")]
    run = run!(ctx, [group], steps, %{"items" => ends})

    assert run.state == :succeeded
    refute is_map_key(run.data, "branches_ended_on")
  end

  @tag :capture_log
  test "a run started again after the group keeps the group's mark", ctx do
    groups = [each(), %{"key" => "after", "name" => "After"}]
    steps = [step("look", "test.look", "each"), step("last", "test.work", "after")]

    failed =
      run!(
        ctx,
        groups,
        steps,
        %{"items" => items(2, %{1 => "capped"}), "fail_once" => ["last"]},
        [%{"from" => "each", "to" => "after"}]
      )

    assert failed.state == :failed
    again = MishkaAutomation.start_run_from!(failed.id, %{}, opts(ctx))
    drain()

    assert %{state: :succeeded, warned: true} = again = read(ctx, again)
    assert again.data["branches_ended_on"] == failed.data["branches_ended_on"]
  end
end
