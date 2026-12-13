# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.CountedForEachTest do
  @moduledoc """
  A For each group that runs a fixed number of times (#131, `rules.times`): it needs no list,
  each run reads `item` (1 to the count) and `index` (0 up) on its own, the join holds every
  answer in order, in a real run and in the sandbox, and a count above the group's items limit,
  or a count beside a list, is a problem of the draft.
  """
  # The engine's jobs are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.Engine.Data
  alias MishkaAutomation.Workflow.Draft

  setup :automation_site

  defp draft(rules) do
    %{
      "meta" => %{"name" => "Ask four times"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{"key" => "ask4", "name" => "Ask 4 times", "mode" => "for_each", "rules" => rules},
        %{"key" => "pick", "name" => "Pick"}
      ],
      "steps" => [
        %{
          "id" => "call",
          "group" => "ask4",
          "type" => "flow.log",
          "name" => "Call",
          "settings" => %{"message" => "call {{item}} at {{index}}"}
        },
        %{
          "id" => "note",
          "group" => "pick",
          "type" => "flow.log",
          "name" => "Note",
          "settings" => %{"message" => "done"}
        }
      ],
      "pipes" => [%{"from" => "ask4", "to" => "pick"}]
    }
  end

  defp run!(ctx, draft, sandbox?) do
    workflow =
      create_workflow!([project_id: ctx.project.id, draft: draft], opts(ctx))

    workflow =
      if sandbox?,
        do: workflow,
        else: MishkaAutomation.publish_workflow!(workflow, %{}, opts(ctx))

    run = start_run!(%{workflow_id: workflow.id, sandbox: sandbox?}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  for sandbox? <- [false, true] do
    test "a counted group runs its steps that many times, each on its own (sandbox: #{sandbox?})",
         ctx do
      run = run!(ctx, draft(%{"times" => 4}), unquote(sandbox?))

      assert run.state == :succeeded
      steps = Data.resolve(run.data["steps"], opts(ctx))
      answers = steps["ask4__join"]["output"]
      assert [_, _, _, _] = answers

      assert Enum.map(answers, & &1["output"]["message"]) == [
               "call 1 at 0",
               "call 2 at 1",
               "call 3 at 2",
               "call 4 at 3"
             ]
    end
  end

  test "it compiles to a for-each step that counts, with no list" do
    {:ok, attrs} = Draft.compile(draft(%{"times" => 4}))
    each = Enum.find(attrs["steps"], &(&1["id"] == "ask4__each"))
    assert each["settings"] == %{"times" => 4}
  end

  test "a count above the group's items limit, or beside a list, is a problem of the draft" do
    assert {:error, [%{group: "ask4", message: message}]} =
             Draft.compile(draft(%{"times" => 5, "max_items" => 4}))

    assert unmarked(message) =~ "runs 5 times; its items limit allows at most 4"

    assert {:error, [%{group: "ask4", message: message}]} =
             Draft.compile(draft(%{"times" => 2, "items" => "input.list"}))

    assert unmarked(message) =~ "not both"
  end

  test "typing a count in the Setup clears the list, and typing a list clears the count" do
    paths = fn values, defaults ->
      Typed.ops(MishkaAutomation.Builder.GroupSetup, "ask4", values, defaults)
      |> Enum.filter(&(&1["path"] in [["rules", "items"], ["rules", "times"]]))
      |> Enum.map(&{&1["path"], &1["value"]})
      |> List.last()
    end

    assert paths.(%{"mode" => "for_each", "items" => "input.list", "times" => "4"}, %{
             items: "input.list"
           }) == {["rules", "items"], nil}

    assert paths.(%{"mode" => "for_each", "items" => "input.other", "times" => "4"}, %{
             times: 4
           }) == {["rules", "times"], nil}
  end
end
