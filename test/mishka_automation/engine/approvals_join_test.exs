# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ApprovalsJoinTest do
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.JoinRule
  alias MishkaAutomation.JoinRule.{Approvals, Count}

  setup :automation_site

  defp ask(index),
    do: %{
      "id" => "ask_#{index}",
      "group" => "teams",
      "type" => "approval",
      "name" => "Team #{index}",
      "settings" => %{"prompt" => "Publish the price change?", "answered_by" => ["role:admin"]}
    }

  defp run!(ctx, join, opts \\ []) do
    pipes =
      [%{"from" => "teams", "to" => "publish"}] ++
        if(opts[:error_path],
          do: [%{"from" => "teams", "to" => "tell", "kind" => "failure", "on" => "error"}],
          else: []
        )

    groups =
      [
        %{"key" => "teams", "name" => "Teams", "mode" => "together", "rules" => join},
        %{"key" => "publish", "name" => "Publish"}
      ] ++ if(opts[:error_path], do: [%{"key" => "tell", "name" => "Tell"}], else: [])

    steps =
      Enum.map(1..5, &ask/1) ++
        [
          %{
            "id" => "publish",
            "group" => "publish",
            "type" => "delay",
            "name" => "Publish",
            "settings" => %{"seconds" => 1}
          }
        ] ++
        if(opts[:error_path],
          do: [
            %{
              "id" => "tell",
              "group" => "tell",
              "type" => "delay",
              "name" => "Tell",
              "settings" => %{"seconds" => 1}
            }
          ],
          else: []
        )

    draft = %{
      "meta" => %{"name" => "Five teams"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => steps,
      "pipes" => pipes
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    run
  end

  defp cards(ctx, run) do
    ctx
    |> opts()
    |> MishkaAutomation.list_waits!()
    |> Enum.filter(&(&1.run_id == run.id and &1.kind == :decision))
    |> Enum.sort_by(& &1.step_id)
  end

  defp answer!(ctx, card, answer) do
    MishkaAutomation.answer_wait!(
      card,
      %{"answer" => answer, "note" => "Checked."},
      opts(ctx, ctx.admin)
    )

    drain()
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))
  defp join_output(run), do: run.data["steps"]["teams__join"]["output"]

  test "five cards, three approvals: the group goes on and the two open cards close", ctx do
    run = run!(ctx, %{"join" => "approvals", "count" => 3})
    cards = cards(ctx, run)
    assert [_, _, _, _, _] = cards

    cards
    |> Enum.zip(["approved", "rejected", "approved", "approved"])
    |> Enum.each(fn {card, answer} -> answer!(ctx, card, answer) end)

    run = reload(ctx, run)
    assert run.current_step_id == "publish"
    assert %{"approved" => 3, "refused" => 1, "skipped" => 1} = join_output(run)
    assert ctx |> cards(run) |> Enum.count(&(&1.state == :open)) == 0
  end

  test "three rejections of five: the group fails at once and takes its failure path", ctx do
    run = run!(ctx, %{"join" => "approvals", "count" => 3}, error_path: true)
    [one, two, three | _open] = cards(ctx, run)

    answer!(ctx, one, "rejected")
    answer!(ctx, two, "rejected")
    assert reload(ctx, run).state == :waiting

    answer!(ctx, three, "rejected")
    run = reload(ctx, run)
    assert run.current_step_id == "tell"
    assert %{"approved" => 0, "refused" => 3, "skipped" => 2} = join_output(run)
    assert run.data["steps"]["teams__join"]["outcome"] == "error"
    assert ctx |> cards(run) |> Enum.count(&(&1.state == :open)) == 0
  end

  test "with no failure path the run fails and says how many were approved, needed and refused",
       ctx do
    run = run!(ctx, %{"join" => "approvals", "count" => 5})
    [card | _rest] = cards(ctx, run)

    answer!(ctx, card, "rejected")
    run = reload(ctx, run)
    assert run.state == :failed
    assert run.error == "Too few were approved: 0 of 5 approved, 5 needed (1 refused)."
  end

  test "an approval among refusals: the failure counts the approved ones, then the refused",
       ctx do
    run = run!(ctx, %{"join" => "approvals", "count" => 4})
    [one, two, three | _open] = cards(ctx, run)

    answer!(ctx, one, "approved")
    answer!(ctx, two, "rejected")
    assert reload(ctx, run).state == :waiting

    answer!(ctx, three, "rejected")

    run = reload(ctx, run)
    assert run.state == :failed
    assert run.error == "Too few were approved: 1 of 5 approved, 4 needed (2 refused)."
  end

  test "a retried group keeps its approval and asks the people who refused again", ctx do
    run = run!(ctx, %{"join" => "approvals", "count" => 4, "retry" => %{"times" => 1}})
    [one, two, three | _open] = cards(ctx, run)

    answer!(ctx, one, "approved")
    answer!(ctx, two, "rejected")
    answer!(ctx, three, "rejected")

    run = reload(ctx, run)
    assert run.state == :waiting
    assert run.data["visits"]["teams__together"] == 2
    asked_again = ctx |> cards(run) |> Enum.filter(&(&1.state == :open))
    assert Enum.map(asked_again, & &1.step_id) == ~w(ask_2 ask_3 ask_4 ask_5)

    asked_again |> Enum.take(3) |> Enum.each(&answer!(ctx, &1, "approved"))
    run = reload(ctx, run)
    assert run.current_step_id == "publish"
    assert %{"approved" => 4, "refused" => 0, "skipped" => 1} = join_output(run)
  end

  test "\"A number of them\" never counts a rejected card as one that succeeded", ctx do
    run = run!(ctx, %{"join" => "count", "count" => 2})
    [one, two, three, four | _open] = cards(ctx, run)

    answer!(ctx, one, "rejected")
    answer!(ctx, two, "rejected")
    run = reload(ctx, run)
    assert run.state == :waiting
    refute run.current_step_id == "publish"

    answer!(ctx, three, "approved")
    answer!(ctx, four, "approved")
    run = reload(ctx, run)
    assert run.current_step_id == "publish"
    assert %{"ok" => 4, "approved" => 2, "refused" => 2, "skipped" => 1} = join_output(run)
  end

  test "\"Every branch\" waits for every branch to finish, a refused one too, and goes on",
       ctx do
    run = run!(ctx, %{"join" => "all"})
    [one | rest] = cards(ctx, run)

    answer!(ctx, one, "rejected")
    assert reload(ctx, run).state == :waiting

    Enum.each(rest, &answer!(ctx, &1, "approved"))
    run = reload(ctx, run)
    assert run.current_step_id == "publish"
    assert %{"ok" => 5, "approved" => 4, "refused" => 1, "skipped" => 0} = join_output(run)
  end

  test "\"A number of them\" counts the branches that succeeded and nobody refused" do
    counts = %{total: 5, needed: 2, ok: 3, refused: 2, failed: 0, open: 2}
    refute Count.met?(counts, %{})
    assert Count.met?(%{counts | ok: 4}, %{})
    assert Count.met?(%{counts | refused: 0, ok: 2}, %{})
    assert JoinRule.approved(counts) == 1
  end

  test "the rule's answers" do
    counts = %{total: 5, needed: 3, ok: 3, refused: 1, failed: 0, open: 2}
    refute Approvals.met?(counts, %{})
    refute Approvals.lost?(counts, %{})
    assert Approvals.met?(%{counts | ok: 4}, %{})
    assert Approvals.lost?(%{counts | ok: 3, refused: 3, open: 2}, %{})
    assert Approvals.unmet(counts, %{}) == :failed
  end
end
