# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.AnswerTest do
  # The engine runs: its Jido processes share the sandbox.
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Test.Engine

  @workflow "admin:dashboard:automation:workflow"

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Content"}, actor: admin, tenant: site.id)

    people =
      for role <- [:runner, :viewer, :publisher, :second], into: %{} do
        user = create_user_with_permissions!([@workflow], site_id: site.id)
        member_role = if role == :second, do: :publisher, else: role

        MishkaAutomation.add_member!(
          %{project_id: project.id, user_id: user.id, role: member_role},
          actor: admin,
          tenant: site.id
        )

        {role, user}
      end

    draft = %{
      "meta" => %{"name" => "Answers"},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
        }
      ]
    }

    workflow =
      %{project_id: project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(actor: admin, tenant: site.id)
      |> MishkaAutomation.publish_workflow!(actor: admin, tenant: site.id)

    run =
      MishkaAutomation.start_run!(%{workflow_id: workflow.id},
        actor: people.runner,
        tenant: site.id
      )

    Engine.drain()
    {:ok, [card]} = MishkaAutomation.deck_waiting(actor: people.publisher, tenant: site.id)

    %{site: site, admin: admin, people: people, run: run, card: card}
  end

  defp opts(ctx, actor), do: [actor: actor, tenant: ctx.site.id]

  test "a refusal without words is refused with the page's sentence", ctx do
    assert {:error, error} =
             MishkaAutomation.answer_wait(
               ctx.card,
               %{"answer" => "rejected", "note" => "  ", "reason_kind" => "wrong"},
               opts(ctx, ctx.people.publisher)
             )

    assert Exception.message(error) =~ "A refusal needs a reason"
  end

  test "a refusal keeps its kind of reason, its words and how long the run waited", ctx do
    assert {:ok, answered} =
             MishkaAutomation.answer_wait(
               ctx.card,
               %{"answer" => "rejected", "note" => "Too early.", "reason_kind" => "not_now"},
               opts(ctx, ctx.people.publisher)
             )

    assert answered.answer_kind == :rejected
    assert answered.reason_kind == :not_now
    assert answered.answered_where == :admin
    assert answered.waited_seconds >= 0
    assert answered.then_text
    assert answered.answered_by_id == ctx.people.publisher.id
  end

  test "an approval is kept as approved and the run goes on", ctx do
    assert {:ok, answered} =
             MishkaAutomation.answer_wait(
               ctx.card,
               %{"answer" => "approved"},
               opts(ctx, ctx.people.publisher)
             )

    assert answered.answer_kind == :approved
    assert answered.reason_kind == nil
    Engine.drain()
    assert MishkaAutomation.get_run!(ctx.run.id, opts(ctx, ctx.admin)).state == :succeeded
  end

  test "a card is given only to a person who may answer it, and the giver may still answer",
       ctx do
    publisher = ctx.people.publisher
    ref = :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_card, :given]])

    assert {:error, error} =
             MishkaAutomation.give_card(ctx.card, ctx.people.viewer.id, opts(ctx, publisher))

    assert Exception.message(error) =~ "Only people who may answer"

    assert {:error, _} = MishkaAutomation.give_card(ctx.card, publisher.id, opts(ctx, publisher))

    assert {:error, _} =
             MishkaAutomation.give_card(
               ctx.card,
               ctx.people.second.id,
               opts(ctx, ctx.people.viewer)
             )

    assert {:ok, given} =
             MishkaAutomation.give_card(
               ctx.card,
               ctx.people.second.id,
               %{note: "You know them."},
               opts(ctx, publisher)
             )

    assert given.given_to_id == ctx.people.second.id
    assert given.given_by_id == publisher.id
    assert given.given_note == "You know them."
    card_id = given.id

    assert_receive {[:mishka_cms, :automation_card, :given], ^ref, %{count: 1},
                    %{wait_id: ^card_id}}

    holder = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    assert {:ok, _} = MishkaAutomation.give_card(given, holder.id, opts(ctx, publisher))

    assert {:ok, back} = MishkaAutomation.take_back_card(given, opts(ctx, publisher))
    assert back.given_to_id == nil
    assert {:error, _} = MishkaAutomation.take_back_card(back, opts(ctx, publisher))

    assert {:ok, _} =
             MishkaAutomation.answer_wait(given, %{"answer" => "approved"}, opts(ctx, publisher))
  end

  test "asking for changes needs words and a step of the card, and keeps how it was answered",
       ctx do
    publisher = ctx.people.publisher
    no_steps = %{"answer" => "changes", "back_to" => "x", "note" => "Plainer."}

    assert {:error, error} =
             MishkaAutomation.answer_wait(ctx.card, no_steps, opts(ctx, publisher))

    assert Exception.message(error) =~ "cannot be sent back"

    card = %{
      ctx.card
      | decision: Map.put(ctx.card.decision, "back_to", [%{"id" => "draft", "name" => "Draft"}])
    }

    empty = %{"answer" => "changes", "back_to" => "draft", "note" => " "}
    assert {:error, error} = MishkaAutomation.answer_wait(card, empty, opts(ctx, publisher))
    assert Exception.message(error) =~ "Say what should change"

    spent = %{card | decision: Map.merge(card.decision, %{"round" => 2, "rounds_cap" => 2})}
    words = %{"answer" => "changes", "back_to" => "draft", "note" => "Plainer."}
    assert {:error, error} = MishkaAutomation.answer_wait(spent, words, opts(ctx, publisher))
    assert Exception.message(error) =~ "Decide now"

    assert {:ok, sent} = MishkaAutomation.answer_wait(card, words, opts(ctx, publisher))
    assert sent.answer_kind == :changes
  end
end
