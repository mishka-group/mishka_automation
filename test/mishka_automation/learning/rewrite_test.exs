# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.RewriteTest do
  @moduledoc """
  "Make it part of the prompt" (#339): what an active lesson offers, and that saving it changes the
  instructions of its step in the draft and nothing else.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge, only: [memory!: 1, share_request: 1]
  import MishkaAutomation.Test.Titles, only: [ready!: 1, titles!: 3]

  alias MishkaAutomation.KnowledgeNote
  alias MishkaAutomation.Learning.{Lessons, Rewrite}

  @lesson "Quote only what the page says about {{input.secret}}."

  setup :automation_site

  setup ctx do
    ctx = ready!(ctx)
    {workflow, _suite} = titles!(ctx, "Titles", 1)
    {:ok, _approved} = ctx |> lesson!(workflow, "write") |> approve(ctx)
    Map.merge(ctx, %{workflow: workflow})
  end

  defp mine(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp lesson!(ctx, workflow, step_id) do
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
        about_step_id: step_id,
        about_ask_id: "ask"
      },
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp approve(note, ctx), do: Lessons.approve(share_request(note).id, "site", ctx.admin)

  defp only(ctx) do
    [%{id: id}] = Lessons.rows(ctx.admin, :active)
    id
  end

  defp draft(ctx), do: MishkaAutomation.get_workflow!(ctx.workflow.id, mine(ctx)).draft

  defp write(draft), do: Enum.find(draft["steps"], &(&1["id"] == "write"))

  test "it is the last line of the step's instructions, and nothing else of the draft changes",
       ctx do
    before = draft(ctx)
    assert {:ok, offer} = Rewrite.offer(only(ctx), ctx.admin)
    assert %{step: "Write a title", workflow: "Titles", instructions: @lesson} = offer

    assert {:ok, _saved} = Rewrite.save(offer, "Be kind.\n" <> offer.instructions, ctx.admin)
    now = draft(ctx)
    assert write(now)["settings"]["instructions"] == "Be kind.\n" <> @lesson

    assert put_in(write(now), ["settings", "instructions"], "") ==
             put_in(write(before), ["settings", "instructions"], "")

    # A save writes the workflow's level into its draft, whoever saves it.
    assert Map.drop(now, ~w(steps limits)) == Map.drop(before, ~w(steps limits))

    assert {:error, said} = Rewrite.offer(only(ctx), ctx.admin)
    assert said =~ "says it already"
  end

  test "a draft somebody changed meanwhile is not written over", ctx do
    {:ok, offer} = Rewrite.offer(only(ctx), ctx.admin)
    changed = put_in(draft(ctx), ["meta", "description"], "Titles of the shop")
    MishkaAutomation.save_draft!(ctx.workflow, changed, mine(ctx))

    assert {:error, said} = Rewrite.save(offer, offer.instructions, ctx.admin)
    assert said =~ "Somebody changed the draft"
    assert draft(ctx)["meta"]["description"] == "Titles of the shop"
    refute write(draft(ctx))["settings"]["instructions"] =~ "Quote only"
  end

  test "a lesson of a step that is gone says so, one of no step and one for a stranger offer nothing",
       ctx do
    id = only(ctx)

    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: create_site!().id)

    assert Rewrite.offer(id, stranger) == :none

    {:ok, %{note_id: gone}} = ctx |> lesson!(ctx.workflow, "removed") |> approve(ctx)
    assert {:error, said} = Rewrite.offer(gone, ctx.admin)
    assert said =~ "no longer in the draft"

    {:ok, %{note_id: general}} = ctx |> lesson!(ctx.workflow, nil) |> approve(ctx)
    assert Rewrite.offer(general, ctx.admin) == :none
  end
end
