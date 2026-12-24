# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.JobInPlaceTest do
  @moduledoc """
  A template whose AI step asks a job with no model on the site, which has a key and other jobs: the
  Use window and the setup name that job and link to the jobs, and another job of the site can be
  picked for the step (`MishkaAutomation.Template.Need`), by a site admin and by a master.
  """
  # serve_localhost!/1 caches the master site for the node, and the stand-in provider is the node's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Template
  alias MishkaAutomation.Test.AI
  alias MishkaCmsCore.Accounts.AdminSite

  @root "/admin/dashboard/automation/templates"
  @need "[data-testid=template-use-need]"
  @form "[data-testid=template-use-window] form[phx-submit=save]"
  @said "The job \"Fast and cheap\" has no model on this site."

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Notes"}, actor: admin, tenant: site.id)
    %{admin: admin, project: project, opts: [actor: admin, tenant: site.id]}
  end

  defp open(user, query) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(user) |> live(@root <> query)
    render_async(view)
    view
  end

  defp said(view, selector), do: view |> element(selector) |> render() |> unmarked()

  defp jobs(workflow),
    do: for(%{"settings" => %{"job" => job}} <- workflow.draft["steps"], do: job)

  defp made(ctx) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(template_key == "meeting_notes")
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "the need names what is missing, and offers the jobs that have a model", ctx do
    {:ok, entry} = Template.fetch("meeting_notes", %{site_id: ctx.site.id, actor: ctx.admin})
    need = fn -> entry |> Template.needs(ctx.site.id, ctx.admin) |> Enum.find(& &1[:steps]) end

    assert %{connected?: false, instead: []} = none = need.()
    assert unmarked(none.why) == @said

    AI.provider!(AI.stand_in!(), ctx.opts)

    assert %{connected?: false, instead: [key]} = need.()
    assert key[:name] == "job_fast_cheap"
    assert [{_leave, ""}, {default, "job:default"}] = key[:options]
    assert default =~ "stand-in-small"

    AI.provider!(AI.stand_in!(), [job: "fast_cheap"] ++ ctx.opts)
    assert %{connected?: true} = met = need.()
    refute Map.has_key?(met, :why)
  end

  test "the Use window says the job without a model and makes the workflow with the one picked",
       ctx do
    AI.provider!(AI.stand_in!(), ctx.opts)
    master = create_user_with_permissions!(["admin:dashboard:*"])
    :ok = AdminSite.keep(master, ctx.site.id)

    for person <- [ctx.admin, master] do
      view = open(person, "?template=meeting_notes&use=1")

      assert said(view, @need) =~ "The job &quot;Fast and cheap&quot; has no model on this site."

      assert has_element?(
               view,
               @need <> " a[href*='section=models']",
               "Which model does which job"
             )

      refute render(view) =~ "A model key"

      form = %{"name" => "Minutes", "instead" => %{"job_fast_cheap" => "job:default"}}
      view |> element(@form) |> render_change(%{"form" => form})
      refute has_element?(view, @need)

      view |> element(@form) |> render_submit(%{"form" => form})
      assert_redirect(view)

      [workflow | _older] = made(ctx)
      assert "default" in jobs(workflow)
      refute "fast_cheap" in jobs(workflow)
    end
  end

  test "left as it is, the workflow is made with its own job", ctx do
    AI.provider!(AI.stand_in!(), ctx.opts)
    view = open(ctx.admin, "?template=meeting_notes&use=1")

    form = %{"name" => "Minutes", "instead" => %{"job_fast_cheap" => ""}}
    view |> element(@form) |> render_change(%{"form" => form})
    assert has_element?(view, @need)
    view |> element(@form) |> render_submit(%{"form" => form})
    assert_redirect(view)

    [workflow] = made(ctx)
    assert "fast_cheap" in jobs(workflow)
  end

  test "the setup says it at Connect, asks at Fill in, and its try uses the job picked", ctx do
    AI.provider!(AI.stand_in!(), ctx.opts)
    view = open(ctx.admin, "?template=meeting_notes&step=2")
    need = ~s([data-testid="template-need-A model key"])

    assert said(view, need) =~ "The job &quot;Fast and cheap&quot; has no model on this site."
    assert has_element?(view, "[data-testid=template-needs-warning]")

    view |> element("[data-testid=template-mark-3]") |> render_click()

    form = %{
      "name" => "Minutes",
      "project_id" => ctx.project.id,
      "instead" => %{"job_fast_cheap" => "job:default"}
    }

    questions = "[data-testid=template-questions] form"
    view |> element(questions) |> render_change(%{"form" => form})
    view |> element("[data-testid=template-mark-2]") |> render_click()
    assert said(view, need) =~ "Another job does its work"
    refute has_element?(view, "[data-testid=template-needs-warning]")

    view |> element("[data-testid=template-mark-3]") |> render_click()
    view |> element(questions) |> render_submit(%{"form" => form})
    assert has_element?(view, "[data-testid=template-setup][data-step=\"4\"]")
    view |> element("[data-testid=template-next]") |> render_click()

    assert [%{template_try: true} = try] = made(ctx)
    refute "fast_cheap" in jobs(try)
  end
end
