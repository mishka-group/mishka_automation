# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.AnswerTest do
  # The engine runs: its Jido processes share the sandbox.
  use MishkaAutomation.Test.Case, async: false

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  require Ash.Query

  alias MishkaAutomation.{People, RunEvent, Scope}

  @workflow "admin:dashboard:automation:workflow"

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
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
      "triggers" => [%{"type" => "manual"}],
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
      |> published_workflow!(actor: admin, tenant: site.id)

    run =
      start_run!(%{workflow_id: workflow.id},
        actor: people.runner,
        tenant: site.id
      )

    drain()
    {:ok, [card]} = MishkaAutomation.deck_waiting(actor: people.publisher, tenant: site.id)

    %{people: people, run: run, card: card}
  end

  test "a member whose role is asked answers with no permission beyond the Decisions page", ctx do
    member =
      create_user_with_permissions!(["admin:dashboard:automation:decision"], site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: member.id, role: :publisher},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    assert {:ok, %{answer_kind: :approved, answered_by_id: answered_by}} =
             MishkaAutomation.answer_wait(ctx.card, %{"answer" => "approved"}, opts(ctx, member))

    assert answered_by == member.id
  end

  # The step's own line of the run's log, and whether "Done by: A person" keeps it.
  defp done_line(ctx) do
    [line] =
      RunEvent
      |> Ash.Query.for_read(:log, %{run_id: ctx.run.id}, opts(ctx, ctx.admin))
      |> Ash.Query.filter(kind == "step_done")
      |> Ash.Query.load(:by_person)
      |> Ash.read!()

    {unmarked(line.message), line.by_person}
  end

  test "the line of an approved step is done by who approved it, a master unnamed", ctx do
    publisher = ctx.people.publisher
    MishkaAutomation.answer_wait!(ctx.card, %{"answer" => "approved"}, opts(ctx, publisher))
    drain()

    assert done_line(ctx) == {"Ask: #{People.display(publisher)} approved", true}
  end

  test "the line of a card a master answered says a master to the site, and names them to themselves",
       ctx do
    master = create_user_with_permissions!(["*"])

    {:ok, _answered} =
      Scope.update(ctx.card, :answer, %{answer: %{"answer" => "approved"}}, master)

    drain()

    assert {"Ask: A master approved", true} = done_line(ctx)

    lines =
      RunEvent
      |> Ash.Query.filter(run_id == ^ctx.run.id and kind == "step_done")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert [%{message: named}] = People.named_lines(lines, master)
    assert unmarked(named) == "Ask: #{People.display(master)} approved"
  end

  test "a card nobody answered in time is the engine's line", ctx do
    ctx.card
    |> Ash.Changeset.for_update(:expire, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.update!()

    drain()
    assert {"Ask: the card ended with no answer" <> _then, false} = done_line(ctx)
  end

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
    drain()
    assert MishkaAutomation.get_run!(ctx.run.id, opts(ctx, ctx.admin)).state == :succeeded
  end

  test "a card is given only to a person who may answer it, and the giver may still answer",
       ctx do
    publisher = ctx.people.publisher
    ref = watch_telemetry([[:mishka_cms, :automation_card, :given]])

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

    # The one it was given to may answer it, and does not take it back; nor does a third person.
    for person <- [ctx.people.second, ctx.people.viewer] do
      assert {:error, _not_theirs} = MishkaAutomation.take_back_card(given, opts(ctx, person))
    end

    assert {:error, refused} =
             MishkaAutomation.take_back_card(given, opts(ctx, ctx.people.second))

    assert Exception.message(refused) =~ "Only the person who gave this card can take it back."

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

    spent = %{card | decision: Map.put(card.decision, "may_send_back", false)}
    words = %{"answer" => "changes", "back_to" => "draft", "note" => "Plainer."}
    assert {:error, error} = MishkaAutomation.answer_wait(spent, words, opts(ctx, publisher))
    assert Exception.message(error) =~ "Decide now"

    assert {:ok, sent} = MishkaAutomation.answer_wait(card, words, opts(ctx, publisher))
    assert sent.answer_kind == :changes
  end

  test "asking for changes sends the run back twice, then only approving or rejecting is left",
       ctx do
    publisher = ctx.people.publisher

    draft = %{
      "meta" => %{"name" => "Rounds"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "first", "name" => "First"}, %{"key" => "ask", "name" => "Ask"}],
      "steps" => [
        %{
          "id" => "first",
          "group" => "first",
          "type" => "condition",
          "name" => "Write the draft",
          "settings" => %{"rules" => [%{"path" => "input.topic", "op" => "eq", "value" => "x"}]}
        },
        %{
          "id" => "ask",
          "group" => "ask",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
        }
      ],
      "pipes" => [%{"from" => "first", "to" => "ask", "on" => "false"}]
    }

    project_id =
      MishkaAutomation.get_run!(ctx.run.id, opts(ctx, ctx.admin))
      |> Ash.load!(:workflow, opts(ctx, ctx.admin))
      |> Map.get(:workflow)
      |> Map.get(:project_id)

    workflow =
      %{project_id: project_id, draft: draft}
      |> published_workflow!(opts(ctx, ctx.admin))

    run = start_run!(%{workflow_id: workflow.id}, opts(ctx, ctx.people.runner))
    drain()

    card = fn ->
      MishkaAutomation.list_waits!(opts(ctx, ctx.admin))
      |> Enum.find(&(&1.run_id == run.id and &1.state == :open))
    end

    words = %{"answer" => "changes", "back_to" => "first", "note" => "Plainer."}

    for _round <- 1..2 do
      open = card.()
      assert open.decision["may_send_back"]
      assert [%{"id" => "first"}] = open.decision["back_to"]

      assert {:ok, %{answer_kind: :changes}} =
               MishkaAutomation.answer_wait(open, words, opts(ctx, publisher))

      drain()
    end

    last = card.()
    refute last.decision["may_send_back"]
    assert {:error, error} = MishkaAutomation.answer_wait(last, words, opts(ctx, publisher))
    assert Exception.message(error) =~ "Decide now"

    assert {:ok, _} =
             MishkaAutomation.answer_wait(last, %{"answer" => "approved"}, opts(ctx, publisher))
  end
end
