# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.HubCardAnswerTest do
  @moduledoc """
  Who answers an MCP hub card (ADR 0021, amendment "who answers a hub card"): approved, the call
  runs as the person it acts as (`acts_as`), so only that person, or someone who reaches their
  site and holds at least their rights, answers it. A master's card is a master's alone, never a
  site admin's; an agent never answers any card.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Decisions.People
  alias MishkaAutomation.Resources.Validations.MayAnswer
  alias MishkaAutomation.{Scope, Wait}

  @deciders [
    "admin:dashboard:automation:decision",
    "admin:api:automation:decision",
    "admin:dashboard:automation:workflow",
    "admin:api:automation:workflow"
  ]

  setup do
    site = create_site!()

    %{
      site: site,
      master: create_user_with_permissions!(["*"]),
      full: create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id),
      automation:
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    }
  end

  # A card as `MishkaAutomation.Hub.Call` opens it for a call that acts as `person`.
  defp card!(site, person, asked \\ nil) do
    asked = asked || ["user:" <> person.id]
    held = Ash.load!(person, [permissions: [:name]], authorize?: false).permissions

    decision = %{
      "kind" => "approval",
      "title" => "An agent asks to use blog:post:publish",
      "tool" => "blog:post:publish",
      "card_class" => "hub",
      "acts_as" => person.id,
      "answered_by" => asked
    }

    Wait
    |> Ash.Changeset.for_create(
      :open_hub,
      %{
        decision: decision,
        title: decision["title"],
        asked: asked,
        acts_with: Enum.map(held, & &1.name),
        until: DateTime.add(DateTime.utc_now(), 3600, :second)
      },
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp approve(card, actor),
    do: Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, actor)

  defp state(site, card), do: Ash.get!(Wait, card.id, authorize?: false, tenant: site.id).state

  defp said({:error, error}), do: Exception.message(error)

  describe "a card whose call acts as a master" do
    test "the site's full admin and its Automation admin are refused, told who can, and it waits",
         ctx do
      card = card!(ctx.site, ctx.master)

      for person <- [ctx.full, ctx.automation] do
        assert MayAnswer.locks([card], person) == %{
                 card.id =>
                   "Only a master can answer this one: the agent asks as somebody who is not of this site."
               }

        assert said(approve(card, person)) =~
                 "Only a master can answer this one: the agent asks as somebody who is not of this site."
      end

      assert state(ctx.site, card) == :open
    end

    test "the master it acts as answers it", ctx do
      card = card!(ctx.site, ctx.master)

      assert MayAnswer.locks([card], ctx.master) == %{}
      assert {:ok, %Wait{state: :answered, answered_by_id: by}} = approve(card, ctx.master)
      assert by == ctx.master.id
    end

    test "another master answers it with at least their rights, and is refused with fewer", ctx do
      card = card!(ctx.site, ctx.master)
      narrow = create_user_with_permissions!(["admin:dashboard:automation:decision"])

      assert said(approve(card, narrow)) =~ "at least the rights"
      assert state(ctx.site, card) == :open

      assert {:ok, %Wait{state: :answered}} = approve(card, create_user_with_permissions!(["*"]))
    end

    test "nobody of the site may be given it, and a site admin cannot give it", ctx do
      card = card!(ctx.site, ctx.master)

      assert People.may_answer(card) == []

      assert {:error, _refused} =
               Scope.update(card, :give, %{to_id: ctx.automation.id}, ctx.full)
    end
  end

  describe "a card whose call acts as a site user" do
    setup %{site: site} do
      %{
        editor:
          create_user_with_permissions!(
            ["admin:dashboard:automation:decision", "admin:dashboard:blog:*"],
            site_id: site.id
          )
      }
    end

    test "of two people who answer the card they both read, only the first is kept", ctx do
      refusal = %{answer: %{"answer" => "rejected", "note" => "Not this one."}}

      for {first, second} <- [
            {ctx.editor, ctx.master},
            {ctx.master, ctx.full},
            {ctx.full, ctx.editor}
          ] do
        card = card!(ctx.site, ctx.editor)
        assert {:ok, _refused} = Scope.update(card, :answer, refusal, first)

        assert {:error, %{errors: [%{field: :answer, message: message}]}} = approve(card, second)
        assert message == "This card is not waiting any more: it was answered or it ended."

        kept = Ash.get!(Wait, card.id, authorize?: false, tenant: ctx.site.id)
        assert {kept.answer_kind, kept.answered_by_id} == {:rejected, first.id}
      end
    end

    test "someone of the site with at least their rights answers it, a narrower admin does not",
         ctx do
      card = card!(ctx.site, ctx.editor)

      assert said(approve(card, ctx.automation)) =~ "at least the rights"
      assert state(ctx.site, card) == :open

      assert card |> People.may_answer() |> Enum.map(& &1.id) |> Enum.sort() ==
               Enum.sort([ctx.editor.id, ctx.full.id])

      assert {:ok, %Wait{state: :answered, answered_by_id: by}} = approve(card, ctx.full)
      assert by == ctx.full.id
    end

    test "the person it acts as answers it, and so does a master", ctx do
      assert {:ok, %Wait{state: :answered}} = approve(card!(ctx.site, ctx.editor), ctx.editor)
      assert {:ok, %Wait{state: :answered}} = approve(card!(ctx.site, ctx.editor), ctx.master)
    end

    test "a site user of another site never answers it", ctx do
      card = card!(ctx.site, ctx.editor)
      other = create_site!()
      stranger = create_user_with_permissions!(["*"], site_id: other.id)

      assert {:error, _refused} = approve(card, stranger)
      assert state(ctx.site, card) == :open
    end

    test "a person who cannot open Decisions is answered by the deciders the card names", ctx do
      buyer = create_user_with_permissions!([], site_id: ctx.site.id)

      decider =
        create_user_with_permissions!(["admin:dashboard:automation:decision"],
          site_id: ctx.site.id
        )

      card =
        card!(ctx.site, buyer, ["user:" <> buyer.id | Enum.map(@deciders, &("permission:" <> &1))])

      assert {:ok, %Wait{state: :answered, answered_by_id: by}} = approve(card, decider)
      assert by == decider.id
    end
  end

  test "an agent never answers, not even the card of the person it acts as", ctx do
    card = card!(ctx.site, ctx.full)
    agent = %{shared: %{hub: %{client_name: "Claude Code", group: "content"}}}

    assert {:error, %Ash.Error.Forbidden{}} =
             card
             |> Ash.Changeset.for_update(:answer, %{answer: %{"answer" => "approved"}},
               actor: ctx.full,
               tenant: ctx.site.id,
               context: agent
             )
             |> Ash.update()

    assert state(ctx.site, card) == :open
  end
end
