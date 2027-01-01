# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.RepairsTest do
  @moduledoc """
  Which checks a step repaired in its run (#420): a no and a later yes of the same try at the step, never
  a yes of another round of a loop or of another item of a For each group.
  """
  # The engine's jobs are every test's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Evals.{CheckSpend, Repairs}
  alias MishkaAutomation.Learning.Week
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.{StepCheck, StepRun, Wait}
  alias MishkaAutomation.Test.AI

  @short %{"check" => "rule.length", "options" => %{"path" => "output.text", "most" => 10}}
  @tea %{"check" => "rule.holds", "options" => %{"path" => "output.text", "texts" => ["tea"]}}

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["stand-in-small"],
      fallback: false
    )

    MishkaCmsCore.Settings.put("automation.checks.fix_rounds", 1, site_id: ctx.site.id)
    assert SiteLimits.fix_rounds(ctx.site.id) == 1

    %{stand_in: stand_in}
  end

  defp draft(rules, pipes) do
    %{
      "meta" => %{"name" => "Write and check"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        Map.merge(%{"key" => "write", "name" => "Write"}, rules),
        %{"key" => "after", "name" => "After"}
      ],
      "steps" => [
        %{
          "id" => "write",
          "group" => "write",
          "type" => "ai.generate",
          "name" => "Write",
          "settings" => %{"prompt" => "Write about tea."},
          "checks" => [@short, @tea]
        },
        %{
          "id" => "after",
          "group" => "after",
          "type" => "flow.log",
          "name" => "After",
          "settings" => %{"message" => "Done."}
        }
      ],
      "pipes" => pipes ++ [%{"from" => "write", "to" => "after"}]
    }
  end

  defp run!(ctx, draft, texts) do
    for text <- texts, do: AI.expect_call(ctx.stand_in, {:text, text})
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp repaired(ctx, run),
    do: for(%{failed: row, round: at} <- Repairs.of_run(run.id, opts(ctx)), do: {row.check, at})

  # Every no of the run, so that what is not repaired is seen to be there.
  defp noes(ctx, run),
    do:
      StepCheck
      |> Ash.Query.filter(run_id == ^run.id and status == :fail)
      |> Ash.count!(opts(ctx))

  test "a check that failed and passed in the next round is repaired, one that passed at once is not",
       ctx do
    run = run!(ctx, draft(%{}, []), ["A long text about tea", "Green tea"])

    assert run.state == :succeeded
    assert repaired(ctx, run) == [{"rule.length", 2}]

    [finding] = MishkaAutomation.Finding |> Ash.read!([load: :repair] ++ opts(ctx))
    assert %{over_why: :fixed, repair: %{rounds: rounds, passed_in: 2}} = finding
    assert [%{round: 1, status: :fail, reason: "" <> _why}, %{round: 2, status: :pass}] = rounds
  end

  test "the month counts each answer once, what was caught and repaired, and no sandbox run",
       ctx do
    run!(ctx, draft(%{}, []), ["A long text about tea", "Green tea"])

    assert %{asked: 4, failed: 1, repaired: 1, let_through: 0, judged: 0, cost: nil, trials: 0} =
             CheckSpend.month(ctx.site.id)

    assert %{asked: 0, failed: 0, repaired: 0, ms: 0} = CheckSpend.month(create_site!().id)
  end

  test "the week counts who passed at the first try, beside the week before, and what was repaired",
       ctx do
    run!(ctx, draft(%{}, []), ["A long text about tea", "Green tea"])

    assert %{first: %{of: 1, passed: 0}, repaired: 1, before: %{first: %{of: 0, passed: 0}}} =
             Week.numbers(ctx.admin)

    before = run!(ctx, draft(%{}, []), ["Green tea"])
    assert %{first: %{of: 2, passed: 1}, repaired: 1} = Week.numbers(ctx.admin)

    # No action moves a run into last week.
    StepRun
    |> Ash.Query.filter(run_id == ^before.id)
    |> Ash.read!(opts(ctx))
    |> Enum.each(
      &Ash.Seed.update!(&1, %{inserted_at: DateTime.add(DateTime.utc_now(), -8, :day)})
    )

    assert %{first: %{of: 1, passed: 0}, before: %{first: %{of: 1, passed: 1}, steps: steps}} =
             Week.numbers(ctx.admin)

    assert steps >= 2
  end

  test "a loop that comes back to the step starts anew: its yes repairs nothing of the time before",
       ctx do
    again = %{
      "from" => "write",
      "to" => "write",
      "kind" => "loop",
      "max_visits" => 2,
      "at_cap" => "pipe",
      "condition" => %{"value" => "steps.write.outcome", "is" => "eq", "compared_with" => "ok"}
    }

    long = "A long text about tea"
    run = run!(ctx, draft(%{}, [again]), [long, long, long, "Green tea"])
    assert run.state == :waiting

    Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open)
    |> Ash.read_one!(opts(ctx))
    |> MishkaAutomation.answer_wait!(%{"answer" => "approved"}, opts(ctx))

    drain()
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded

    # Only the rounds of the last time it came to the step.
    for finding <- Ash.read!(MishkaAutomation.Finding, [load: :repair] ++ opts(ctx)),
        do: assert(%{rounds: [_first, _second], passed_in: 2} = finding.repair)

    assert noes(ctx, run) == 3
    assert [{"rule.length", 2}] = repaired(ctx, run)
  end

  test "each item of a For each group is a try of its own", ctx do
    rules = %{"mode" => "for_each", "rules" => %{"times" => 2, "max_parallel" => 1}}
    long = "A long text about tea"
    run = run!(ctx, draft(rules, []), [long, "Green tea", long, long])

    assert noes(ctx, run) == 3
    assert [{"rule.length", 2}] = repaired(ctx, run)
  end
end
