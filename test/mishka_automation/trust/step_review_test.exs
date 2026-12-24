# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.StepReviewTest do
  @moduledoc """
  "When a person looks at this step" on a step's Guard (#155): Before holds the step on a card
  before it runs at any level, After lets it run and holds its result on a card before the run
  goes on, If it fails asks a person only when it failed after its tries; a step left by the
  level, and a step that asks a person itself, are as they were.
  """
  # The engine runs: its Jido processes share the sandbox.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Builder.{StepGuard, Typed}
  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Test.Work
  alias MishkaAutomation.Wait

  setup :automation_site

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()
    :ok
  end

  defp work(id, fields \\ %{}),
    do:
      Map.merge(
        %{
          "id" => id,
          "group" => "main",
          "type" => "test.work",
          "name" => "Do " <> id,
          "retry" => %{"max_attempts" => 1}
        },
        fields
      )

  defp run!(ctx, steps, input \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Looked at"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => steps,
      "pipes" => []
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx, ctx.admin))
      |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx, ctx.admin))
    drain()
    reread(ctx, run)
  end

  defp reread(ctx, %{id: id}), do: MishkaAutomation.get_run!(id, opts(ctx, ctx.admin))

  defp open_cards(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision and state == :open)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  # Calls of the step `step` in `run`, summed over its keys (`<run>:...:<step>:...`).
  defp calls(run, step) do
    for {key, n} <- Work.effects(),
        String.starts_with?(key, run.id),
        step in String.split(key, ":"),
        reduce: 0,
        do: (sum -> sum + n)
  end

  defp answer!(ctx, card, answer) do
    {:ok, _answered} = MishkaAutomation.answer_wait(card, answer, opts(ctx, ctx.admin))
    drain()
  end

  test "Before holds the step on a card at level 4, where it would run alone, and runs it once let",
       ctx do
    run = run!(ctx, [work("a", %{"review" => "before"}), work("b")])

    assert run.state == :waiting
    assert calls(run, "a") == 0
    assert [card] = open_cards(ctx, run)
    assert {card.purpose, card.decision["review"]} == {:review, "before"}
    assert card.decision["prompt"] =~ "as its Guard says"
    assert card.decision["subject"] == "Do a"
    assert card.decision["why"] == "Its Guard asks a person before it runs, at every level."
    assert card.decision["on_reject"] == "stop"

    assert Card.reject_text(card.decision) ==
             "The run stops with your reason. The step never runs."

    assert Card.look_name(card.decision) == "Its Guard: a look before it runs"

    answer!(ctx, card, %{"answer" => "approved"})

    run = reread(ctx, run)
    assert run.state == :succeeded
    assert {calls(run, "a"), calls(run, "b")} == {1, 1}
  end

  test "After runs the step, then holds its result; let through, the run goes on without running it again",
       ctx do
    run = run!(ctx, [work("a", %{"review" => "result"}), work("b")])

    assert run.state == :waiting
    assert {calls(run, "a"), calls(run, "b")} == {1, 0}
    assert [card] = open_cards(ctx, run)
    assert card.decision["title"] =~ ~s(Go on after "Do a")
    assert {card.purpose, card.decision["review"]} == {:review, "result"}
    assert [%{"id" => "b"}] = card.decision["next"]

    assert Card.reject_text(card.decision) ==
             "The run stops with your reason. Nothing after this step runs."

    answer!(ctx, card, %{"answer" => "approved"})

    run = reread(ctx, run)
    assert run.state == :succeeded
    assert {calls(run, "a"), calls(run, "b")} == {1, 1}
    assert run.data["steps"]["a"]["outcome"] == "ok"
  end

  test "After refused stops the run there, and what follows never runs", ctx do
    run = run!(ctx, [work("a", %{"review" => "result"}), work("b")])
    [card] = open_cards(ctx, run)

    answer!(ctx, card, %{
      "answer" => "rejected",
      "note" => "Wrong numbers.",
      "reason_kind" => "not_now"
    })

    run = reread(ctx, run)
    assert run.state == :cancelled
    assert run.error =~ ~s(The result of "Do a" was not let through: Wrong numbers)
    assert {calls(run, "a"), calls(run, "b")} == {1, 0}
  end

  test "If it fails asks nobody while the step works", ctx do
    run = run!(ctx, [work("a", %{"review" => "error"}), work("b")])

    assert run.state == :succeeded
    assert open_cards(ctx, run) == []
  end

  test "If it fails asks a person once its tries are used up; let, it is tried once more", ctx do
    run = run!(ctx, [work("a", %{"review" => "error"}), work("b")], %{"fail_once" => ["a"]})

    assert run.state == :waiting
    assert [card] = open_cards(ctx, run)
    assert card.decision["title"] =~ ~s(Try "Do a" once more?)
    assert card.decision["subject"] =~ "failed once"
    assert {card.purpose, card.decision["review"]} == {:review, "error"}
    assert card.decision["on_reject"] == "fail"
    assert Card.reject_text(card.decision) == "The failure goes on: the run fails."
    assert Card.reject_label(card.decision) == "Reject"

    answer!(ctx, card, %{"answer" => "approved"})

    run = reread(ctx, run)
    assert run.state == :succeeded
    assert {calls(run, "a"), calls(run, "b")} == {2, 1}
  end

  test "If it fails refused goes on as the failure would have", ctx do
    run = run!(ctx, [work("a", %{"review" => "error"}), work("b")], %{"fail_steps" => ["a"]})
    [card] = open_cards(ctx, run)

    answer!(ctx, card, %{
      "answer" => "rejected",
      "note" => "Leave it.",
      "reason_kind" => "not_now"
    })

    run = reread(ctx, run)
    assert run.state == :failed
    assert run.error =~ "Do a failed: step a failed"
    assert {calls(run, "a"), calls(run, "b")} == {1, 0}
  end

  test "a step left by the level, and one that asks a person itself, are as they were", ctx do
    plain = run!(ctx, [work("a"), work("b")])
    assert plain.state == :succeeded

    approval = %{
      "id" => "ok",
      "group" => "main",
      "type" => "approval",
      "name" => "Agree",
      "review" => "before",
      "settings" => %{"prompt" => "Go on?", "answered_by" => ["role:publisher"]}
    }

    asked = run!(ctx, [approval, work("b")])
    assert asked.state == :waiting
    assert [%{purpose: :step}] = open_cards(ctx, asked)
  end

  test "the Guard keeps a choice, and By the level as none" do
    ops = fn value -> Typed.ops(StepGuard, "a", %{"review" => value}, %{}) end

    assert Enum.find(ops.("result"), &(&1["path"] == ["review"]))["value"] == "result"
    assert Enum.find(ops.("level"), &(&1["path"] == ["review"]))["value"] == nil

    assert Enum.map(StepGuard.reviews(), &elem(&1, 1)) == ["level", "before", "result", "error"]
  end

  test "If it fails names the error path a refusal takes, and a refusal takes it", ctx do
    steps = [work("a", %{"review" => "error"}), Map.merge(work("mend"), %{"group" => "mend"})]

    draft = %{
      "meta" => %{"name" => "Mended"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}, %{"key" => "mend", "name" => "Mend"}],
      "steps" => steps,
      "pipes" => [%{"from" => "main", "to" => "mend", "kind" => "failure", "on" => "error"}]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx, ctx.admin))
      |> at_level!(4)

    run =
      start_run!(
        %{workflow_id: workflow.id, input: %{"fail_steps" => ["a"]}},
        opts(ctx, ctx.admin)
      )

    drain()
    [card] = open_cards(ctx, reread(ctx, run))
    assert Card.on_reject(card.decision) == {"fail", "Do mend", nil}
    assert Card.reject_text(card.decision) =~ "The failure goes on: the run takes its error path"

    answer!(ctx, card, %{"answer" => "rejected", "note" => "Mend it.", "reason_kind" => "not_now"})

    run = reread(ctx, run)
    assert {run.state, calls(run, "mend")} == {:succeeded, 1}
  end

  test "a look nobody answers in time is refused: After stops the run, If it fails lets the failure go on",
       ctx do
    result = run!(ctx, [work("a", %{"review" => "result"}), work("b")])
    [card] = open_cards(ctx, result)
    expire!(ctx, card)

    result = reread(ctx, result)
    assert result.state == :cancelled
    assert result.error =~ ~s(Nobody looked at the result of "Do a" in time)

    failed = run!(ctx, [work("a", %{"review" => "error"})], %{"fail_steps" => ["a"]})
    [card] = open_cards(ctx, failed)
    expire!(ctx, card)

    failed = reread(ctx, failed)
    assert failed.state == :failed
    assert failed.error =~ "Do a failed"

    assert Card.expired_text(card.decision) ==
             "Nobody answered in time, so it was not tried again. The failure went on: the run failed"
  end

  defp expire!(ctx, card) do
    {:ok, _expired} =
      card
      |> Ash.Changeset.for_update(:expire, %{},
        tenant: ctx.site.id,
        context: %{private: %{ash_oban?: true}},
        authorize?: false
      )
      |> Ash.update()

    drain()
  end
end
