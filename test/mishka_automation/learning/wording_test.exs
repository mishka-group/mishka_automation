# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.WordingTest do
  @moduledoc """
  A model works a lesson into a step's instructions (#339): what it is sent, what it is not, and which of its
  texts are offered. The model is the stand-in.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals, only: [example!: 3]
  import MishkaAutomation.Test.Knowledge, only: [memory!: 1, share_request: 1]
  import MishkaAutomation.Test.Titles, only: [draft: 2, ready!: 1, titles!: 3]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.KnowledgeNote
  alias MishkaAutomation.Learning.{Lessons, Wording}
  alias MishkaAutomation.Test.AI

  @before "Write for buyers.\nUse short words."
  @lesson "Quote only what the page says."
  @open "the handmade blue mug from our own small pottery holds half a litre"
  @held "every order leaves the shop on the next working day before noon"

  setup :automation_site
  setup :set_req_test_to_shared

  setup ctx do
    ctx = ready!(ctx)
    {workflow, suite} = titles!(ctx, "Titles", 0)
    settings = %{"prompt" => "A title about {{input.about}}", "instructions" => @before}
    MishkaAutomation.save_draft!(workflow, draft("Titles", settings), opts(ctx))
    example!(suite, "A mug", input: %{"start" => %{"about" => @open}}, expect: expect())
    held = [input: %{"start" => %{"about" => @held}}, expect: expect(), held: true]
    example!(suite, "The post", held)

    note =
      KnowledgeNote
      |> Ash.Changeset.for_create(
        :learn,
        %{
          memory_id: memory!(ctx.site).id,
          workflow_id: workflow.id,
          title: "Quote the page",
          text: @lesson,
          source: "From 2 answers people refused or sent back",
          about_workflow_id: workflow.id,
          about_step_id: "write",
          about_ask_id: "ask"
        },
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()

    {:ok, _approved} = Lessons.approve(share_request(note).id, "site", ctx.admin)
    [%{id: id}] = Lessons.rows(ctx.admin, :active)
    Map.merge(ctx, %{workflow: workflow, id: id})
  end

  defp expect, do: [{"rule.length", %{path: "steps.write.output.text", most: 200}}]

  defp proposed(ctx, text) do
    AI.expect_call(ctx.stand_in, {:object, %{"instructions" => text}})
    Wording.propose(ctx.id, ctx.admin)
  end

  test "it reads the instructions, the prompt and the lesson, and none of the examples", ctx do
    assert Wording.available?(ctx.site.id)
    text = "Write for buyers.\nUse short words, and only what the page says."
    assert {:ok, %{offer: offer, lines: lines, repeats: nil, wrote: wrote}} = proposed(ctx, text)
    assert %{by: %{"models" => [%{"id" => "stand-in-" <> _size}]}, at: %DateTime{}} = wrote
    assert %{instructions: ^text, before: @before, lesson: @lesson} = offer

    assert lines == [
             del: "Use short words.",
             ins: "Use short words, and only what the page says."
           ]

    asked = JSON.encode!(AI.assert_asked(ctx.stand_in).body)
    for part <- ["Use short words.", "A title about", @lesson], do: assert(asked =~ part)
    for example <- [@open, @held, "A mug", "The post"], do: refute(asked =~ example)

    # Nothing is saved by it.
    [step] = MishkaAutomation.get_workflow!(ctx.workflow.id, opts(ctx)).draft["steps"]
    assert step["settings"]["instructions"] == @before
  end

  test "a text that repeats an example says which, and never the name of a held-back one", ctx do
    assert {:ok, %{repeats: said}} =
             proposed(ctx, "Say: the handmade BLUE mug from our own small pottery.")

    assert unmarked(said) =~ ~s(It repeats the text of "A mug")

    assert {:ok, %{repeats: said}} =
             proposed(ctx, "Say every order leaves the shop on the next working day.")

    assert said =~ "a held-back example"
    refute said =~ "The post"
  end

  test "one that is much longer, says nothing new or does not come is not offered", ctx do
    assert {:error, said} = proposed(ctx, String.duplicate("Quote the page. ", 10))
    assert said =~ "much longer than the instructions"
    assert {:error, said} = proposed(ctx, @before)
    assert said =~ "nothing to change"

    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: create_site!().id)

    assert {:error, said} = Wording.propose(ctx.id, stranger)
    assert said =~ "not one you may change"
  end
end
