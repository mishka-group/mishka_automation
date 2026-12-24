# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.LessonsTest do
  @moduledoc """
  What people refused changes the next run (#338), on the real engine with "A URL to a draft blog post,
  with approval" (`MishkaAutomation.Test.UrlToDraft`): three refused drafts become one lesson in the
  night, a person approves it for the workflow, and the next draft is asked for with it, there and
  nowhere else; retired, the draft after is asked for without it.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.UrlToDraft
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Learning.{Effect, Lessons, Proposals}
  alias MishkaAutomation.Test.{AI, BlogDesk}

  @lesson "Name a price only when the page gives one."

  setup :set_req_test_to_shared

  setup do
    BlogDesk.install!()
    site = create_site!()

    admin =
      create_user_with_permissions!(
        [
          "admin:dashboard:automation:*",
          "admin:dashboard:automation:knowledge:share",
          "admin:dashboard:automation:knowledge:write",
          "admin:dashboard:blog:post"
        ],
        site_id: site.id
      )

    ctx = %{site: site, admin: admin, project: create_project!(actor: admin, tenant: site.id)}
    ctx = Map.merge(ctx, models!(site, admin, %{}))
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(site.id)
    Map.put(ctx, :workflow, made!(ctx))
  end

  # What the model that writes the draft was sent, of a run that stops at its card.
  defp drafted!(ctx, workflow) do
    page!()
    facts!(ctx)
    writes!(ctx)
    run = run!(ctx, workflow)
    {_facts, _system} = asked(ctx)
    {message, _system} = asked(ctx)
    {run, message}
  end

  defp refuse!(ctx, reason) do
    {run, _message} = drafted!(ctx, ctx.workflow)

    answer!(ctx, run, %{
      "answer" => "rejected",
      "reason_kind" => "wrong",
      "note" => reason,
      "lesson" => false
    })
  end

  test "three refusals become a lesson, and the approved lesson is in the next draft's request",
       ctx do
    for reason <- ["It invents a price.", "The page names no price.", "Where is 12 euros from?"],
        do: refuse!(ctx, reason)

    AI.expect_call(ctx.stand_in, {:object, %{"lesson" => @lesson}})
    assert [_note] = Proposals.site(ctx.site.id, DateTime.utc_now())
    AI.assert_asked(ctx.stand_in)

    assert [%{text: @lesson, places: places} = lesson] = Lessons.rows(ctx.admin, :proposed)
    assert ["step", "workflow", "project", "site"] = Enum.map(places, & &1.value)

    assert [_one, _two, %{note: "It invents a price."}] = Lessons.judged(lesson.id, ctx.admin)

    {_run, before} = drafted!(ctx, ctx.workflow)
    refute before =~ @lesson

    assert {:ok, %{state: :approved}} =
             Lessons.approve(lesson.request_id, "workflow", ctx.admin)

    {_run, message} = drafted!(ctx, ctx.workflow)
    assert message =~ @lesson

    {_run, elsewhere} = drafted!(ctx, made!(ctx))
    refute elsewhere =~ @lesson

    assert [%{read_by: 1, effect: effect}] = Lessons.rows(ctx.admin, :active)
    assert effect.before == {0, 3}
    assert Effect.verdict(effect) == :early

    assert {:ok, _old} = Lessons.retire(lesson.id, "It made them vague.", ctx.admin)
    {_run, message} = drafted!(ctx, ctx.workflow)
    refute message =~ @lesson
    assert [%{why: "It made them vague."}] = Lessons.rows(ctx.admin, :retired)
  end
end
