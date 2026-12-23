# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.KnowledgeLessonTest do
  @moduledoc """
  A rejection that teaches (#315), on the pages and the real engine: a person rejects a draft in
  Decisions with "Keep this as a lesson" on, the card says where the lesson waits, Knowledge
  lists it under the requests and under Lessons, its page opens the run it came from, and once it
  is approved for the project another of its workflows reads it. As a site admin, and as a master.

  The engine's jobs are drained in the test and the pages serve `localhost`, so this module runs
  on its own (`MishkaAutomation.Test.KnowledgePageCase`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, only: [index!: 1, share_request: 1]

  require Ash.Query

  alias MishkaAutomation.{KnowledgeNote, Run}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index, as: Decisions
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Run.Words

  @reason "Every version number needs a link to the changelog."

  setup ctx do
    admin =
      create_user_with_permissions!(
        [
          "admin:dashboard:automation:*",
          "admin:dashboard:automation:knowledge:write",
          "admin:dashboard:automation:knowledge:share"
        ],
        site_id: ctx.site.id
      )

    project = create_project!(%{name: "Content"}, actor: admin, tenant: ctx.site.id)
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(ctx.site.id)

    %{admin: admin, admin_conn: log_in(build_conn_for_host(), admin), project: project}
  end

  defp workflow!(ctx, name, step) do
    published_workflow!(
      %{
        project_id: ctx.project.id,
        draft: %{
          "meta" => %{"name" => name},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "desk", "name" => "Desk"}],
          "steps" => [Map.put(step, "group", "desk")]
        }
      },
      actor: ctx.admin,
      tenant: ctx.site.id
    )
  end

  defp judged!(ctx),
    do:
      workflow!(ctx, "Release post", %{
        "id" => "ask",
        "type" => "approval",
        "name" => "Read the draft",
        "settings" => %{"prompt" => "Publish it?", "answered_by" => ["role:publisher"]}
      })

  defp reads!(ctx),
    do:
      workflow!(ctx, "Newsletter", %{
        "id" => "find",
        "type" => "knowledge.search",
        "name" => "Read Knowledge",
        "settings" => %{"query" => "changelog link of a version number"}
      })

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, actor: ctx.admin, tenant: ctx.site.id)
    drain()
    Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
  end

  defp lesson(ctx) do
    KnowledgeNote
    |> Ash.Query.filter(kind == :lesson)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp hits(run), do: run.data["steps"]["find"]["output"]["hits"] || []

  defp said(view), do: view |> render() |> unmarked()

  for who <- [:admin_conn, :master_conn] do
    test "a rejected draft teaches the project's workflows once a person approves it: #{who}",
         ctx do
      conn = ctx[unquote(who)]
      run = run!(ctx, judged!(ctx))
      newsletter = reads!(ctx)

      {:ok, decisions, _html} = live(conn, Decisions.address(%{"tab" => "waiting"}))
      render_async(decisions)
      decisions |> element("[data-testid=chosen-reject]") |> render_click()
      assert said(decisions) =~ "a person approves it before a step reads it"

      decisions
      |> form("[id^=reject-form] form")
      |> render_submit(%{"form" => %{"note" => @reason, "reason_kind" => "wrong"}})

      note = lesson(ctx)

      {:ok, answered, _html} =
        live(conn, Decisions.address(%{"tab" => "answered", "card" => note.from_card_id}))

      render_async(answered)
      assert said(answered) =~ "Stopped. Kept as a lesson. It waits in Knowledge"

      title = "Reviewer said: " <> @reason
      number = Words.number(run)

      index!(ctx.site)
      assert hits(run!(ctx, newsletter)) == [], "a waiting lesson is read by no step"

      {:ok, knowledge, _html} = open_knowledge(conn)

      row = "[data-testid=knowledge-share-row][data-origin=lesson]"
      assert knowledge |> element(row) |> render() |> unmarked() =~ title

      assert knowledge |> element(row) |> render() |> unmarked() =~
               "Proposed from a rejected draft, run #{number}"

      assert has_element?(knowledge, row <> " [data-testid=knowledge-share-now]", "Workflow")

      assert knowledge
             |> element(row <> " [data-testid=knowledge-share-want]")
             |> render()
             |> unmarked() =~ "All Content workflows"

      knowledge |> element("[data-testid=knowledge-kinds-les]") |> render_click()
      render_async(knowledge)
      assert has_element?(knowledge, "[data-testid=knowledge-note-title]", "Reviewer said:")

      {:ok, page, _html} = open_knowledge(conn, :note, note)
      assert said(page) =~ "It waits for a person"
      assert said(page) =~ "A lesson waits for a person."
      assert said(page) =~ @reason
      assert has_element?(page, "a[href='#{Routes.run_path(run.id)}']", number)

      knowledge |> element("[data-testid=knowledge-share-approve]") |> render_click()

      knowledge
      |> form("#knowledge-share-approve-window form")
      |> render_submit(%{"form" => %{"to_scope" => "project", "why" => "It holds for all"}})

      assert %{state: :fresh, scope: :project} = lesson(ctx)
      assert share_request(note) == nil

      index!(ctx.site)
      assert [%{"title" => read}] = hits(run!(ctx, newsletter))
      assert unmarked(read) == title

      {:ok, page, _html} = open_knowledge(conn, :note, note)
      refute said(page) =~ "It waits for a person"
      assert said(page) =~ "Lesson"
      assert has_element?(page, "a[href='#{Routes.run_path(run.id)}']", number)
    end
  end
end
