# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.TrialWaysTest do
  @moduledoc """
  The builder's own try of a draft, each way once (`MishkaAutomation.Builder.Trial.each_way/3`, #446):
  which ways there are, what each run did, and the drafts no try may start by itself.
  """
  # The step types are plugins on a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.Trial
  alias MishkaAutomation.Run
  alias MishkaAutomation.Run.Answer

  setup :automation_site

  setup do
    id = "trial-ways-#{System.unique_integer()}"

    # A try waits for its run: the queue is worked while it waits.
    :telemetry.attach(id, Answer.waiting_event(), fn _, _, _, _ -> drain() end, nil)
    on_exit(fn -> :telemetry.detach(id) end)
  end

  @labels [%{"key" => "bad_words", "means" => "Bad"}, %{"key" => "clean", "means" => "Clean"}]

  defp draft(more \\ %{}) do
    Map.merge(
      %{
        "triggers" => [%{"type" => "webhook"}],
        "groups" => [%{"key" => "check", "name" => "Check"}, %{"key" => "tell", "name" => "Tell"}],
        "steps" => [
          %{
            "id" => "sort",
            "name" => "Look for bad words",
            "group" => "check",
            "type" => "ai.classify",
            "settings" => %{"prompt" => "{{input.message}}", "labels" => @labels},
            "ends_on" => ["clean", "unsure"]
          },
          %{
            "id" => "say",
            "name" => "Write it down",
            "group" => "tell",
            "type" => "flow.log",
            "settings" => %{"message" => "{{steps.sort.output.label}}"}
          }
        ],
        "pipes" => [%{"from" => "check", "to" => "tell", "on" => "bad_words"}]
      },
      more
    )
  end

  defp each_way(ctx, draft) do
    workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    Trial.each_way(workflow, ctx.admin, %{})
  end

  defp states(%{"steps" => steps}), do: Map.new(steps, &{&1["step"], &1["state"]})

  test "a draft has a way for each outcome it names, the step answered so" do
    assert [bad, clean, unsure] = Trial.ways(draft())
    assert Enum.map([bad, clean, unsure], & &1.way) == ["bad_words", "clean", "unsure"]

    assert %{"sort" => %{"outcome" => "clean", "output" => %{"label" => "clean"}}} =
             clean.stand_ins

    log = %{
      "id" => "a",
      "group" => "check",
      "type" => "flow.log",
      "settings" => %{"message" => "Hi"}
    }

    assert [%{step: nil}] = Trial.ways(draft(%{"steps" => [log], "pipes" => []}))
  end

  test "each is run once in the sandbox: one goes on, the others end, and no model is asked",
       ctx do
    assert %{"ways" => [bad, clean, unsure]} = each_way(ctx, draft())
    assert %{"way" => "bad_words", "decides" => "sort", "state" => "succeeded"} = bad
    assert states(bad)["say"] == "done"
    assert states(clean)["say"] == "skipped"
    assert unsure["way"] == "unsure"

    runs = for try <- [bad, clean, unsure], do: Ash.get!(Run, try["run_id"], opts(ctx))
    assert Enum.all?(runs, &(&1.sandbox and &1.input == %{"message" => "Hello"}))
  end

  test "an outside step set to run for real, and a start that holds a save up, are left to a person",
       ctx do
    real = %{
      "id" => "call",
      "name" => "Call them",
      "group" => "check",
      "type" => "http",
      "settings" => %{"method" => "POST", "url" => "https://example.com/hook"},
      "sandbox" => %{"mode" => "run"}
    }

    assert %{"why_not" => why} = each_way(ctx, draft(%{"steps" => [real], "pipes" => []}))
    assert why =~ "Call them"
    assert Ash.count!(Run, opts(ctx)) == 0
  end
end
