# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChecksLessonLinksTest do
  @moduledoc """
  A finding and its lesson lead to each other on Checks and learning (#423), a lesson says why it was proposed, and a
  person writes one from a finding: on a site, and for a master on All sites.
  """
  # The master site is kept for the whole node, and so are the model stand-in's provider and the jobs.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Lessons
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{Finding, Knowledge, KnowledgeNote}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @to_lesson "[data-testid=checks-finding-to-lesson]"
  @write "[data-testid=checks-finding-write-lesson]"
  @evidence "[data-testid=checks-lessons-evidence]"

  setup :serve_localhost!

  setup %{site: site} do
    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:automation:knowledge:share"],
        site_id: site.id
      )

    opts = [actor: admin, tenant: site.id]
    {:ok, _made} = Knowledge.ensure_memories(site.id)
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts ++ [fallback: false, models: ["stand-in-small"]])
    ctx = %{site: site, admin: admin, opts: opts, stand_in: stand_in}
    ctx = Map.put(ctx, :project, create_project!(opts))
    {run, _workflow} = repaired_run!(ctx)
    [finding] = Ash.read!(Finding, opts)

    master = create_user_with_permissions!(["admin:dashboard:*"])
    AdminSite.keep(master, AdminSite.all())
    Map.merge(ctx, %{run: run, finding: finding, master: master})
  end

  defp page(user, query) do
    {:ok, view, _html} =
      build_conn_for_host() |> log_in(user) |> live(Routes.checks_path(query))

    settled(view)
  end

  defp press(view, selector) do
    view |> element(selector) |> render_click()
    settled(view)
  end

  defp lesson!(ctx) do
    says!(ctx.stand_in, %{
      "does" => "new",
      "lesson" => "Write two words, no more.",
      "why" => "It was too long twice."
    })

    [%{note_id: id}] = taught!(ctx.run)
    id
  end

  test "a finding leads to its lesson and the lesson back to it", ctx do
    id = lesson!(ctx)

    for user <- [ctx.admin, ctx.master] do
      view = page(user, tab: "findings", findings: "all")
      assert has_element?(view, "[data-testid=finding-lesson]", "Led to a lesson")

      view = page(user, tab: "findings", findings: "all", finding: ctx.finding.id)
      assert has_element?(view, "[data-testid=checks-finding-lesson]", "waits for a person")
      refute has_element?(view, @write)
      press(view, @to_lesson)

      view = page(user, tab: "lessons", lesson: id)
      assert has_element?(view, "[data-testid=checks-lessons-writer]", "the lesson writer")
      assert has_element?(view, "[data-testid=checks-lesson-by]", "stand-in-small")
      assert has_element?(view, "[data-testid=checks-lessons-why]", "too long twice")

      assert view |> element(@evidence) |> render() |> unmarked() =~
               "failed in round 1, passed in round 2"

      assert has_element?(view, @evidence <> "[href*='#{ctx.run.id}']")
      assert has_element?(view, "[data-testid=checks-lessons-finding]")
    end
  end

  test "a person writes a lesson from a finding, and it waits", ctx do
    view = page(ctx.admin, tab: "findings", findings: "all", finding: ctx.finding.id)
    press(view, @write)
    render_submit(view, "question_confirm", %{"reason" => "Say it in two words."})
    settled(view)
    assert has_element?(view, @to_lesson)
    refute has_element?(view, @write)

    assert [%{id: id, state: :needs_approval}] = lessons(ctx)
    view = page(ctx.admin, tab: "lessons", lesson: id)
    assert has_element?(view, "[data-testid=checks-lessons-writer]", "Written by")
    assert has_element?(view, @evidence, "What a check found")
  end

  test "a master on All sites writes one on the finding's own site", ctx do
    view = page(ctx.master, tab: "findings", findings: "all", finding: ctx.finding.id)
    press(view, @write)
    render_submit(view, "question_confirm", %{"reason" => "Say it in two words."})
    settled(view)
    assert has_element?(view, @to_lesson)
    assert [%{site_id: site_id}] = lessons(ctx)
    assert site_id == ctx.site.id
  end

  test "who keeps no notes is not offered it, and sees no lesson", ctx do
    _id = lesson!(ctx)

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: reader.id, role: :viewer},
      ctx.opts
    )

    view = page(reader, tab: "findings", findings: "all", finding: ctx.finding.id)
    assert has_element?(view, "[data-testid=checks-finding-drawer]")
    refute has_element?(view, @to_lesson)
    refute has_element?(view, @write)
  end

  test "the list is kept to a check and to what the lessons came from", ctx do
    id = lesson!(ctx)
    row = "[data-testid=lessons-row][data-lesson='#{id}']"

    for user <- [ctx.admin, ctx.master] do
      view = page(user, tab: "lessons", check: "rule.length")
      assert has_element?(view, row)
      assert has_element?(view, "[data-testid=checks-lessons-check]", "at most this many letters")

      for other <- [[check: "text.links"], [kind: "answer"]] do
        view = page(user, [tab: "lessons"] ++ other)
        refute has_element?(view, row)
        assert has_element?(view, "[data-testid=lessons-none]")
      end

      assert user |> page(tab: "lessons", kind: "check") |> has_element?(row)

      view = page(user, tab: "lessons")
      for key <- ~w(check kind), do: press(view, "[data-testid=checks-pick-#{key}]")
      assert has_element?(view, "[data-testid=checks-picker]")
      refute has_element?(view, "[data-testid=checks-picker][aria-busy]")
    end
  end

  defp lessons(%{opts: opts}),
    do: KnowledgeNote |> Ash.Query.filter(kind == :lesson) |> Ash.read!(opts)
end
