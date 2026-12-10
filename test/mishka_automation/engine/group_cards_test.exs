# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.GroupCardsTest do
  @moduledoc """
  Three approval cards side by side in one "together" group: the journal names each step it
  started and each card it sent, says how each card ended (approved, rejected, or no answer and
  what followed, as `MishkaAutomation.Decisions.Card.expired_text/1` says it), and a card's step
  that woke keeps its waiting row as it was, never skipped when the gate closes.
  """

  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.StepRun

  require Ash.Query

  setup :automation_site

  defp ask(index),
    do: %{
      "id" => "a#{index}",
      "group" => "start",
      "type" => "approval",
      "name" => "Approve as team #{index}",
      "settings" => %{"prompt" => "Team #{index}: go on?", "answered_by" => ["role:admin"]}
    }

  defp run!(ctx) do
    draft = %{
      "meta" => %{"name" => "Three teams"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{
          "key" => "start",
          "name" => "Start",
          "mode" => "together",
          "rules" => %{"join" => "approvals", "count" => 2}
        }
      ],
      "steps" => Enum.map(1..3, &ask/1),
      "pipes" => []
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
    |> Map.new(&{&1.step_id, &1})
  end

  defp answer!(ctx, card, answer) do
    MishkaAutomation.answer_wait!(
      card,
      %{"answer" => answer, "note" => "Checked."},
      opts(ctx, ctx.admin)
    )

    drain()
  end

  defp expire!(ctx, card) do
    card
    |> Ash.Changeset.for_update(:expire, %{},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.update!()

    drain()
  end

  defp journal(ctx, run),
    do: run.id |> MishkaAutomation.run_journal!(opts(ctx)) |> Enum.sort_by(& &1.seq)

  defp messages(lines, kind), do: for(%{kind: ^kind, message: m} <- lines, do: m)

  test "each step's start and card is its own named line", ctx do
    run = run!(ctx)
    lines = journal(ctx, run)

    for index <- 1..3 do
      name = "Approve as team #{index}"
      assert Enum.count(messages(lines, "step_started"), &(&1 =~ name)) == 1
      assert Enum.count(messages(lines, "wait_opened"), &(&1 =~ name)) == 1
    end
  end

  test "a card nobody answered says so and what followed, never done; approvals say approved",
       ctx do
    run = run!(ctx)
    %{"a1" => one, "a2" => two, "a3" => three} = cards(ctx, run)

    expire!(ctx, one)
    answer!(ctx, two, "approved")
    answer!(ctx, three, "approved")

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded

    done = ctx |> journal(run) |> messages("step_done")
    [ended] = Enum.filter(done, &(&1 =~ "team 1"))
    refute ended =~ "done"
    assert ended =~ "no answer"
    assert ended =~ Card.expired_text(one.decision)

    for index <- 2..3 do
      [line] = Enum.filter(done, &(&1 =~ "team #{index}"))
      assert line =~ "approved"
      refute line =~ "done"
    end
  end

  test "a rejected card inside the group says rejected, never done", ctx do
    run = run!(ctx)
    %{"a1" => one, "a2" => two, "a3" => three} = cards(ctx, run)

    answer!(ctx, one, "rejected")
    answer!(ctx, two, "approved")
    answer!(ctx, three, "approved")

    [line] = ctx |> journal(run) |> messages("step_done") |> Enum.filter(&(&1 =~ "team 1"))
    assert line =~ "rejected"
    refute line =~ "done"
  end

  test "a card's step that woke keeps its waiting row; the gate skips only what still waited",
       ctx do
    run = run!(ctx)
    %{"a1" => one, "a2" => two, "a3" => three} = cards(ctx, run)

    expire!(ctx, one)
    answer!(ctx, two, "approved")
    answer!(ctx, three, "approved")

    rows =
      StepRun
      |> Ash.Query.filter(run_id == ^run.id and not is_nil(branch_id))
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert length(rows) == 6
    refute Enum.any?(rows, &(&1.state == :skipped))
    assert Enum.count(rows, &(&1.state == :waiting)) == 3
    assert Enum.count(rows, &(&1.state == :succeeded)) == 3
  end

  test "a card still open when two approvals closed the gate is skipped with its step", ctx do
    run = run!(ctx)
    %{"a2" => two, "a3" => three} = cards(ctx, run)

    answer!(ctx, two, "approved")
    answer!(ctx, three, "approved")

    [open] =
      StepRun
      |> Ash.Query.filter(run_id == ^run.id and step_id == "a1")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert open.state == :skipped
  end
end
