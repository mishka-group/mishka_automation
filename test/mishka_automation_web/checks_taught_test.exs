# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChecksTaughtTest do
  @moduledoc """
  What a repair led to, where the work is read (#423): the step's record in One run and the Checks tab of a coding task,
  for the site's admin, a master on All sites and a person who reads no lessons.
  """
  # The master site is kept for the whole node, and so are the model stand-in's provider and the jobs.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Dev.Generator, only: [generate: 1, coding_task: 1]
  import MishkaAutomation.Test.Lessons
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Knowledge, LessonReview}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Routes

  @line "[data-testid=taught-line]"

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
    %{admin: admin, project: create_project!(opts), stand_in: stand_in}
  end

  defp open(user, path) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(user) |> live(path)
    render_async(view)
    view
  end

  defp master!, do: create_user_with_permissions!(["admin:dashboard:*"])

  test "a step's record says that a lesson was proposed, with the way to it", ctx do
    {run, _workflow} = repaired_run!(ctx)
    view = open(ctx.admin, Routes.run_path(run.id))
    refute has_element?(view, @line)

    says!(ctx.stand_in, %{"does" => "new", "lesson" => "Write two words, no more."})
    [%{note_id: id}] = taught!(run)

    for user <- [ctx.admin, master!()] do
      view = open(user, Routes.run_path(run.id))
      assert has_element?(view, @line <> "[data-came=new]", "A lesson was proposed.")
      assert [href] = view |> element(@line <> " a") |> render() |> attribute("href")
      assert href =~ "tab=lessons"
      assert href =~ "lesson=" <> id
    end
  end

  test "the open page hears it, and says why no lesson was asked for", ctx do
    {:ok, _put} =
      MishkaCmsCore.Settings.put("automation.learning.month_cap", 0, site_id: ctx.site.id)

    {run, _workflow} = repaired_run!(ctx)
    view = open(ctx.admin, Routes.run_path(run.id))
    [%{why: why}] = taught!(run)
    settled(view)
    assert has_element?(view, @line <> "[data-came=skipped]", "No lesson was asked for.")
    assert view |> element(@line) |> render() |> unmarked() =~ unmarked(why)
    refute has_element?(view, @line <> " a")
  end

  test "who reads runs and no lessons sees the line without the way", ctx do
    {run, _workflow} = repaired_run!(ctx)
    says!(ctx.stand_in, %{"does" => "new", "lesson" => "Write two words, no more."})
    [_review] = taught!(run)

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: reader.id, role: :viewer},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    view = open(reader, Routes.run_path(run.id))
    assert has_element?(view, @line, "A lesson was proposed.")
    refute has_element?(view, @line <> " a")
  end

  test "a coding task's Checks tab says it under its rounds", ctx do
    task =
      [project_id: ctx.project.id, actor: ctx.admin, tenant: ctx.site.id]
      |> coding_task()
      |> generate()
      |> Ash.Seed.update!(%{state: :done, taught_at: DateTime.utc_now()})

    # Only the lesson writer's own job writes one.
    Ash.Seed.seed!(LessonReview, %{
      site_id: ctx.site.id,
      project_id: ctx.project.id,
      task_id: task.id,
      kind: :coding,
      state: :done,
      came: :nothing,
      why: "It was a slip.",
      check: "test",
      check_name: "Tests"
    })

    for user <- [ctx.admin, master!()] do
      view = open(user, Routes.coding_job_path(task.id) <> "?tab=checks")
      assert has_element?(view, "[data-testid=job-rounds] " <> @line, "nothing to learn")
      assert has_element?(view, @line, "It was a slip.")
    end
  end

  defp attribute(html, name),
    do: html |> LazyHTML.from_fragment() |> LazyHTML.attribute(name)
end
