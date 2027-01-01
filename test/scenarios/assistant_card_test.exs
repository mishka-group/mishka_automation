# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AssistantCardTest do
  @moduledoc """
  A call of the page editor's assistant that asks a person first (#412): one card in Decisions and in the
  talk, answered by whoever may answer it, after which the answer goes on. A no, or nobody, ends that part
  and the answer says so. What it changes lands on the page that is open now, as one undo step.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.AI.Assistant.Card
  alias MishkaAutomation.{AssistantMessage, People, Scope, Wait}
  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Test.{AI, AssistantPage}
  alias MishkaCmsBuilder.EditorSession
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Authoring.Tree.Serializer

  @page "admin:dashboard:runtime:page"
  @apply "builder:document:apply"

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    {:ok, _rule} = Rules.add(ctx.admin, ctx.site.id, %{tool: @apply, cap: :ask})

    %{
      stand_in: stand_in,
      page: create_page!(site_id: ctx.site.id, template: ~s(<div id="root"><h1>Shop</h1></div>)),
      editor: create_user_with_permissions!([@page], site_id: ctx.site.id)
    }
  end

  defp person(%{who: :master}), do: create_user_with_permissions!(["admin:dashboard:*"])
  defp person(ctx), do: ctx.editor

  defp adds(ctx, label, text) do
    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "builder-document-apply",
       %{
         "input" => %{
           "source" => "page",
           "id" => ctx.page.id,
           "label" => label,
           "ops" => [%{"kind" => "insert", "index" => 0, "template" => "<p>#{text}</p>"}]
         }
       }}
    )
  end

  defp says(ctx, text), do: AI.expect_call(ctx.stand_in, {:text, text})

  defp now(document) do
    {:ok, session} = EditorSession.fetch(document.token)
    session
  end

  defp heex(document), do: Serializer.serialize(now(document).tree)

  defp asked!(ctx, document, person, text \\ "Say that we are open today.") do
    assert {:ok, answer} = Assistant.ask(document, text, person)
    drain()
    again(ctx, answer)
  end

  defp again(ctx, %{run_id: run_id}), do: AssistantMessage.of_run(run_id, ctx.site.id)

  defp card!(answer, person) do
    assert %{card: %Wait{} = card} = shown = Card.read(answer, person)
    {card, shown}
  end

  defp says_yes!(card, person) do
    assert {:ok, _answered} = Card.answer(card, :yes, person)
    drain()
  end

  defp deck(ctx, person) do
    Wait
    |> Ash.Query.for_read(:deck_waiting, %{}, actor: person, tenant: ctx.site.id)
    |> Ash.read!(page: false)
    |> Enum.map(& &1.id)
  end

  for who <- [:site_admin, :master] do
    @tag who: who
    test "a #{who} says yes in the talk, twice, and the page gets one undo step", ctx do
      person = person(ctx)
      document = AssistantPage.open_page!(ctx.page, person)
      before = heex(document)

      adds(ctx, "A line", "Open today")
      answer = asked!(ctx, document, person)

      assert answer.state == :working
      assert heex(document) == before
      {card, shown} = card!(answer, person)
      assert shown.may?
      assert unmarked(card.title) =~ "Let the assistant use"
      assert card.decision["body"] =~ "A line"
      assert card.decision["about"]["link"] =~ ctx.page.id
      assert card.id in deck(ctx, ctx.admin)

      adds(ctx, "A second line", "Until six")
      says_yes!(card, person)
      assert heex(document) =~ "Open today"
      {second, _shown} = ctx |> again(answer) |> card!(person)
      refute second.id == card.id

      says(ctx, "Both lines are in.")
      says_yes!(second, person)

      answer = again(ctx, answer)
      assert %{state: :done, note: nil, text: "Both lines are in."} = answer
      assert [_one, _two] = answer.changed
      assert heex(document) =~ "Until six"

      assert [_one_step] = now(document).past
      assert {:ok, _undone} = EditorSession.undo(document.token)
      assert heex(document) == before
    end
  end

  test "a no ends that part, the model hears it and the answer says who said no to what", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    before = heex(document)
    adds(ctx, "A line", "Open today")
    answer = asked!(ctx, document, ctx.editor)
    {card, _shown} = card!(answer, ctx.editor)

    says(ctx, "I left the page as it is.")
    assert {:ok, _answered} = Card.answer(card, :no, ctx.editor)
    drain()

    answer = again(ctx, answer)
    assert %{state: :stopped, changed: [], text: "I left the page as it is."} = answer
    assert unmarked(answer.note) =~ "said no, so this was not done: "
    assert unmarked(answer.next) =~ "Say how you want it instead"
    assert heex(document) == before

    AI.assert_asked(ctx.stand_in)
    told = JSON.encode!(AI.assert_asked(ctx.stand_in).body["messages"])
    assert unmarked(told) =~ "The person said no to this."
  end

  test "answered in Decisions by somebody else, with words, the answer goes on as who asked",
       ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    adds(ctx, "A line", "Open today")
    answer = asked!(ctx, document, ctx.editor)
    {card, _shown} = card!(answer, ctx.editor)

    adds(ctx, "Another", "Closed")
    assert {:ok, _} = Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)
    drain()
    assert heex(document) =~ "Open today"

    # The card as it was read here is answered already.
    assert {:error, "" <> _why} = Card.answer(card, :yes, ctx.editor)

    {second, _shown} = ctx |> again(answer) |> card!(ctx.editor)
    no = %{"answer" => "rejected", "note" => "We are open.", "reason_kind" => "wrong"}
    says(ctx, "The first line is in.")
    assert {:ok, _} = Scope.update(second, :answer, %{answer: no}, ctx.admin)
    drain()

    answer = again(ctx, answer)
    assert %{state: :done, changed: [_one]} = answer
    assert unmarked(answer.note) =~ "The reason: We are open."
    refute heex(document) =~ "Closed"
  end

  test "somebody who edits the page too reads the card, and may not answer it", ctx do
    other = create_user_with_permissions!([@page], site_id: ctx.site.id)
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    adds(ctx, "A line", "Open today")
    answer = asked!(ctx, document, ctx.editor)

    {card, shown} = card!(answer, other)
    refute shown.may?
    assert shown.who == People.by_id([ctx.editor.id], other)[ctx.editor.id].name
    assert {:error, "" <> _why} = Card.answer(card, :yes, other)
    assert %{card: %{state: :open}} = Card.read(answer, ctx.editor)
  end

  test "the page that was loaded again goes on, and one that is still open keeps its answer",
       ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    adds(ctx, "A line", "Open today")
    answer = asked!(ctx, document, ctx.editor)

    # A second page of the same person takes nothing over.
    assert :ok = Assistant.take_up(document, answer, ctx.editor)
    assert again(ctx, answer).ask == answer.ask

    :ok = MishkaCmsBuilder.Assistant.done(answer.ask)
    assert :ok = Assistant.take_up(document, answer, ctx.editor)
    refute again(ctx, answer).ask == answer.ask

    {card, _shown} = card!(answer, ctx.editor)
    says(ctx, "It is in.")
    says_yes!(card, ctx.editor)
    assert %{state: :done} = again(ctx, answer)
    assert heex(document) =~ "Open today"
  end

  test "a yes after the page was closed changes nothing, and the answer says so", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    before = heex(document)
    adds(ctx, "A line", "Open today")
    answer = asked!(ctx, document, ctx.editor)
    {card, _shown} = card!(answer, ctx.editor)

    :ok = MishkaCmsBuilder.Assistant.done(answer.ask)
    says(ctx, "I could not change it.")
    says_yes!(card, ctx.editor)

    assert %{state: :stopped, changed: [], tried: ["A line", why]} = again(ctx, answer)
    assert unmarked(why) =~ "no longer being asked for here"
    assert heex(document) == before
  end

  test "a card waits twelve hours whatever the site counts, and says that nobody answered", ctx do
    :ok = counts_waiting!(ctx)
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    adds(ctx, "A line", "Open today")
    answer = asked!(ctx, document, ctx.editor)
    {card, _shown} = card!(answer, ctx.editor)
    assert DateTime.diff(card.until, card.inserted_at, :hour) in 11..12

    says(ctx, "I left it.")

    card
    |> Ash.Changeset.for_update(:expire, %{}, authorize?: false, tenant: ctx.site.id)
    |> Ash.update!()

    drain()
    assert %{state: :stopped} = answer = again(ctx, answer)
    assert unmarked(answer.note) =~ "Nobody answered in time"
  end

  test "Stop ends the answer and its card", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    adds(ctx, "A line", "Open today")
    answer = asked!(ctx, document, ctx.editor)
    {card, _shown} = card!(answer, ctx.editor)

    assert :ok = Assistant.stop(document, ctx.editor)
    drain()
    assert %{state: :stopped} = again(ctx, answer)
    assert Card.read(answer, ctx.editor) == nil
    assert deck(ctx, ctx.admin) == []
    assert {:error, "" <> _why} = Card.answer(card, :yes, ctx.editor)
  end

  defp counts_waiting!(ctx) do
    %{count_waiting: key} = Defaults.setting_keys()
    {:ok, _setting} = MishkaCmsCore.Settings.put(key, true, site_id: ctx.site.id)
    :ok
  end
end
