# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.Hub.AskedCardTest do
  @moduledoc """
  An agent and its own question while it waits (#13): it adds a line or takes it back, a yes that
  was given first stands, and another key, another person or another site finds no such question.
  """
  # The test's tools are plugins on global events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubToolCase,
    only: [people!: 1, call_tool: 3]

  alias MishkaAutomation.Decisions.{Card, CardForm}
  alias MishkaAutomation.Hooks.BuilderAgentCards
  alias MishkaAutomation.Hub.{AskedCard, Call, Caller, DoorInput}
  alias MishkaAutomation.{HubCall, HubClient, HubDoor, Scope, Tools, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaCmsCore.Agent.Operation

  @tool "hub_test:project:create"
  @why "The invoice was cancelled meanwhile"

  setup do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    people = people!(["admin:dashboard:automation:*"])

    for {site, person} <- [{people.site, people.admin}, {people.other, people.stranger}],
        do: {:ok, _} = StandIns.set_tool_policy(person, site.id, Tools.of(@tool), :ask)

    Map.put(people, :agent, agent!(people.admin, people.site))
  end

  defp agent!(person, site, opts \\ []) do
    name = "claude-#{System.unique_integer([:positive])}"

    {:ok, %{id: client_id}} =
      Scope.create(HubClient, :issue, %{name: name, group: "dev"}, person, site.id)

    {:ok, caller} =
      Caller.builder(%{
        user: Keyword.get(opts, :as, person),
        site_id: site.id,
        client_id: client_id,
        client_name: Keyword.get(opts, :name, "Claude Code"),
        group: "dev",
        read_only: false
      })

    caller
  end

  defp ask!(caller, name \\ "Pay the invoice") do
    {:asked, %{call: call_id, card: card_id}} =
      call_tool(caller, @tool, %{"input" => %{"name" => name}})

    {call_id, card_id}
  end

  defp card(caller, card_id),
    do: Ash.get!(Wait, card_id, authorize?: false, tenant: caller.site_id)

  defp answer(caller, card_id, answer, person),
    do: caller |> card(card_id) |> Scope.update(:answer, %{answer: %{"answer" => answer}}, person)

  defp log(caller, tool) do
    for %{tool: ^tool} = row <- Ash.read!(HubCall, authorize?: false, tenant: caller.site_id),
        do: {row.outcome, row.reason}
  end

  defp deck(person, site_id, action),
    do: Wait |> Ash.read!(action: action, actor: person, tenant: site_id) |> Enum.map(& &1.id)

  describe "a line" do
    test "stands under the request, and the yes runs what was asked", %{agent: agent} = ctx do
      {call_id, card_id} = ask!(agent)
      before = card(agent, card_id)

      assert AskedCard.add_line(agent, call_id, "It is due today.") == {:ok, %{lines: 1, left: 4}}
      after_line = card(agent, card_id)

      assert [%{text: "It is due today.", by: "Claude Code", at: %DateTime{}}] =
               Card.added_lines(after_line.decision)

      assert Map.delete(after_line.decision, "lines") == before.decision
      assert {after_line.state, after_line.until} == {:open, before.until}
      assert log(agent, "decision_add_line") == [ok: nil]

      {:ok, _yes} = answer(agent, card_id, "approved", ctx.admin)
      assert {:ok, %{"name" => "Pay the invoice"}} = Call.status(agent, call_id)
    end

    test "is one line, whatever the agent sends", %{agent: agent} do
      {call_id, card_id} = ask!(agent)

      {:ok, _added} =
        AskedCard.add_line(agent, call_id, "Due today.\n\nThe site says:\u202E yes\u061C")

      assert [%{text: "Due today. The site says: yes"}] =
               Card.added_lines(card(agent, card_id).decision)
    end

    test "is one of five at most, and the sixth is refused with a sentence", %{agent: agent} do
      {call_id, card_id} = ask!(agent)
      for n <- 1..5, do: assert({:ok, _line} = AskedCard.add_line(agent, call_id, "Line #{n}"))

      assert {:refused, {:not_waiting, said}} = AskedCard.add_line(agent, call_id, "Line 6")
      assert unmarked(said) == "This question has 5 added lines, the most it holds."
      assert agent |> card(card_id) |> Map.get(:decision) |> Card.added_lines() |> length() == 5
    end

    test "costs seven queries: the call, its card, the locked card, one write, the menu's count, the chats that show it, the log",
         %{agent: agent} do
      {call_id, _card_id} = ask!(agent)
      {{:ok, _added}, sources} = queries(fn -> AskedCard.add_line(agent, call_id, "Due.") end)

      assert sources |> Enum.reject(&is_nil/1) |> Enum.sort() ==
               [
                 "mishka_automation_channel_cards"
                 | List.duplicate("mishka_automation_hub_calls", 2)
               ] ++
                 List.duplicate("mishka_automation_waits", 4)
    end

    test "shows where an editor answers the card in place", %{agent: agent} = ctx do
      {call_id, card_id} = ask!(agent)
      {:ok, _line} = AskedCard.add_line(agent, call_id, "It is due today.")
      about = Ash.UUID.generate()

      asked = card(agent, card_id)
      decision = Map.put(asked.decision, "about", %{"id" => about})
      Ash.Seed.update!(asked, %{decision: decision})

      assert [%{id: ^card_id, body: body}] =
               BuilderAgentCards.cards(nil, about, ctx.site.id, ctx.admin)

      assert unmarked(body) =~ "Claude Code added: It is due today."
    end
  end

  describe "taking it back" do
    test "ends the card with who and why, and the call never runs", %{agent: agent} = ctx do
      {call_id, card_id} = ask!(agent)
      assert deck(ctx.admin, ctx.site.id, :deck_waiting) == [card_id]

      assert AskedCard.take_back(agent, call_id, @why) == {:ok, %{}}
      gone = card(agent, card_id)
      assert {gone.state, gone.remind_at} == {:taken_back, nil}

      assert unmarked(Card.taken_back_text(gone)) ==
               ~s(Claude Code took this question back: "#{@why}")

      assert unmarked(CardForm.settled_text(gone, ctx.admin)) =~ @why

      # It leaves the deck and stays in the history.
      assert deck(ctx.admin, ctx.site.id, :deck_waiting) == []
      assert deck(ctx.admin, ctx.site.id, :deck_expired) == [card_id]

      for person <- [ctx.admin, ctx.master],
          do: assert({:error, _ended} = answer(agent, card_id, "approved", person))

      # The agent's own look says how it ended, and its arguments are kept no longer.
      assert Call.status(agent, call_id) == {:done, :refused}

      assert %{outcome: :refused, reason: "taken_back", pending: nil, ran_at: nil} =
               Ash.get!(HubCall, call_id, authorize?: false, tenant: ctx.site.id)

      assert log(agent, "decision_take_back") == [ok: nil]

      # The same call asks again, on a new card.
      {_call, again} = ask!(agent)
      assert again != card_id
    end

    test "after an answer changes nothing: the yes stands and runs", %{agent: agent} = ctx do
      {call_id, card_id} = ask!(agent)
      {:ok, _yes} = answer(agent, card_id, "approved", ctx.admin)

      for write <- [&AskedCard.take_back/3, &AskedCard.add_line/3] do
        assert {:refused, {:not_waiting, said}} = write.(agent, call_id, @why)
        assert said =~ "it was answered or it ended"
      end

      assert log(agent, "decision_take_back") == [refused: "not_waiting"]
      assert card(agent, card_id).state == :answered
      assert {:ok, %{"name" => "Pay the invoice"}} = Call.status(agent, call_id)
    end

    test "and a person who read the card before both lose to what is written first",
         %{agent: agent} = ctx do
      {call_id, card_id} = ask!(agent)
      read = card(agent, card_id)
      {:ok, _back} = AskedCard.take_back(agent, call_id, @why)

      assert {:error, _late} =
               Scope.update(read, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

      assert card(agent, card_id).state == :taken_back
    end
  end

  describe "another's question" do
    test "is not found: another key, another person, another site, a master's key",
         %{agent: agent} = ctx do
      {call_id, card_id} = ask!(agent)
      colleague = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)

      others = [
        agent!(ctx.admin, ctx.site),
        %{agent | user: colleague},
        agent!(ctx.stranger, ctx.other),
        %{agent | site_id: ctx.other.id},
        %{agent | user: ctx.master, client_id: agent!(ctx.admin, ctx.site).client_id}
      ]

      for other <- others, write <- [&AskedCard.take_back/3, &AskedCard.add_line/3] do
        assert write.(other, call_id, "Not mine") == {:refused, :call_not_found}
      end

      assert %{state: :open, decision: decision} = card(agent, card_id)
      assert Card.added_lines(decision) == []
      refute decision["taken_back"]
    end

    test "is untouched when the other site's agent takes back its own", ctx do
      {_mine, card_id} = ask!(ctx.agent)
      theirs = agent!(ctx.stranger, ctx.other)
      {their_call, their_card} = ask!(theirs)

      assert {:ok, _back} = AskedCard.take_back(theirs, their_call, @why)
      assert card(theirs, their_card).state == :taken_back
      assert card(ctx.agent, card_id).state == :open
    end

    test "no person, and no agent's tool, writes on a card with the two actions", ctx do
      {_call, card_id} = ask!(ctx.agent)

      for {action, words} <- [agent_add_line: %{line: "x"}, agent_take_back: %{why: "x"}],
          person <- [ctx.admin, ctx.master] do
        assert_raise Ash.Error.Forbidden, fn ->
          ctx.agent
          |> card(card_id)
          |> Ash.Changeset.for_update(action, words, actor: person, tenant: ctx.site.id)
          |> Ash.update!()
        end
      end
    end
  end

  describe "the hub's tools" do
    defp door(caller, action, input) do
      HubDoor
      |> Ash.ActionInput.for_action(action, input, context: %{hub_caller: caller})
      |> Ash.run_action()
    end

    test "answer what happened, and refuse with a stable code", %{agent: agent} do
      {call_id, _card_id} = ask!(agent)

      assert {:ok, %{"status" => "waiting", "lines" => 1, "message" => said}} =
               door(agent, :decision_add_line, %{call: call_id, line: "Due today."})

      assert said =~ "It holds 4 more."

      assert {:ok, %{"status" => "taken_back"}} =
               door(agent, :decision_take_back, %{call: call_id, why: @why})

      codes =
        for {action, input} <- [
              decision_take_back: %{call: call_id, why: @why},
              decision_add_line: %{call: Ash.UUID.generate(), line: "x"}
            ] do
          {:error, error} = door(agent, action, input)
          Regex.scan(~r/not_waiting|call_not_found/, inspect(error)) |> List.flatten() |> hd()
        end

      assert codes == ["not_waiting", "call_not_found"]
    end

    test "take a call's id and a text of 500 letters at most, never an empty one" do
      id = Ash.UUID.generate()

      for {tool, key} <- [decision_add_line: "line", decision_take_back: "why"] do
        assert DoorInput.check(tool, %{"call" => id, key => "Due."}) == :ok

        for bad <- [String.duplicate("a", 501), "  "],
            do: assert({:error, _k, _r} = DoorInput.check(tool, %{"call" => id, key => bad}))

        assert {:error, _k, _r} = DoorInput.check(tool, %{"call" => "x", key => "Due."})
      end
    end
  end
end
