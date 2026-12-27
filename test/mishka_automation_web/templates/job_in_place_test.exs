# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.JobInPlaceTest do
  @moduledoc """
  A template whose AI step asks a job with no model on the site, which has a key and other jobs: the
  Use window and the setup name that job, and another job of the site that can do the step's work is
  picked for it already (`MishkaAutomation.Template.Need`), for a site admin and for a master.
  """
  # serve_localhost!/1 caches the master site for the node, and the stand-in provider is the node's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Pictures, only: [seeing!: 3]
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

  # The choice a form shows for the job without a model.
  defp picked(view, form),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(form <> " select[name='form[instead][job_fast_cheap]'] option[selected]")
      |> LazyHTML.attribute("value")

  defp need(ctx, template) do
    {:ok, entry} = Template.fetch(template, %{site_id: ctx.site.id, actor: ctx.admin})
    entry |> Template.needs(ctx.site.id, ctx.admin) |> Enum.find(& &1[:steps])
  end

  defp made(ctx, template \\ "meeting_notes") do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(template_key == ^template)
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
    assert [{default, "job:default"}, {_leave, "later"}] = key[:options]
    assert default =~ "stand-in-small"
    assert key[:default] == "job:default"

    AI.provider!(AI.stand_in!(), [job: "fast_cheap"] ++ ctx.opts)
    assert %{connected?: true} = met = need.()
    refute Map.has_key?(met, :why)
  end

  test "with no Default the first job that has a model is picked, and Default stands first",
       ctx do
    AI.provider!(AI.stand_in!(), [job: "writing"] ++ ctx.opts)
    assert %{instead: [key]} = need(ctx, "meeting_notes")
    assert [{_writing, "job:writing"}, {_leave, "later"}] = key[:options]
    assert key[:default] == "job:writing"

    AI.provider!(AI.stand_in!(), ctx.opts)
    assert %{instead: [key]} = need(ctx, "meeting_notes")
    assert ["job:default", "job:writing", "later"] = Enum.map(key[:options], &elem(&1, 1))
    assert key[:default] == "job:default"
  end

  describe "a template that looks at a picture" do
    test "is not offered a job whose model reads none, and says so", ctx do
      AI.provider!(AI.stand_in!(), ctx.opts)
      assert %{connected?: false, instead: [], why: why} = need(ctx, "describe_images")

      assert unmarked(why) =~ ~s(The job "Fast and cheap" has no model on this site.)
      assert unmarked(why) =~ "No other job here reads pictures."

      seeing!(ctx.site, ctx.admin, job: "writing")
      assert %{instead: [key]} = need(ctx, "describe_images")
      assert [{writing, "job:writing"}, {_leave, "later"}] = key[:options]
      assert writing =~ ~r"haiku"i
      assert key[:default] == "job:writing"
    end

    test "has Default picked when its model reads pictures", ctx do
      seeing!(ctx.site, ctx.admin, job: "default")
      assert %{instead: [key]} = need(ctx, "describe_images")
      assert key[:default] == "job:default"
    end
  end

  test "pressing on in the Use window makes a workflow a model answers", ctx do
    seeing!(ctx.site, ctx.admin, job: "default")
    view = open(ctx.admin, "?template=describe_images&use=1")

    assert picked(view, @form) == ["job:default"]
    refute has_element?(view, @need)
    view |> element(@form) |> render_submit()
    assert_redirect(view)

    [workflow] = made(ctx, "describe_images")
    assert jobs(workflow) == ["default"]
    assert MishkaAutomation.AI.Unanswered.steps(workflow.draft["steps"], ctx.site.id) == []
  end

  test "a master on All sites who picks the site in the Use window has it picked too", ctx do
    AI.provider!(AI.stand_in!(), ctx.opts)
    master = create_user_with_permissions!(["admin:dashboard:*"])
    view = open(master, "?template=meeting_notes&use=1")
    view |> element(@form) |> render_change(%{"form" => %{"name" => "Minutes of Monday"}})

    render_patch(view, @root <> "?template=meeting_notes&use=1&site=#{ctx.site.id}")

    assert picked(view, @form) == ["job:default"]
    assert has_element?(view, @form <> " input[name='form[name]'][value='Minutes of Monday']")
    refute has_element?(view, @need)
  end

  test "the Use window says the job without a model and makes the workflow with the one picked",
       ctx do
    AI.provider!(AI.stand_in!(), ctx.opts)
    master = create_user_with_permissions!(["admin:dashboard:*"])
    :ok = AdminSite.keep(master, ctx.site.id)

    for person <- [ctx.admin, master] do
      view = open(person, "?template=meeting_notes&use=1")

      form = %{"name" => "Minutes", "instead" => %{"job_fast_cheap" => "later"}}
      view |> element(@form) |> render_change(%{"form" => form})
      assert said(view, @need) =~ "The job &quot;Fast and cheap&quot; has no model on this site."
      assert picked(view, @form) == ["later"]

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

    form = %{"name" => "Minutes", "instead" => %{"job_fast_cheap" => "later"}}
    view |> element(@form) |> render_change(%{"form" => form})
    assert has_element?(view, @need)
    view |> element(@form) |> render_submit(%{"form" => form})
    assert_redirect(view)

    [workflow] = made(ctx)
    assert "fast_cheap" in jobs(workflow)
  end

  test "the setup has another job picked at Connect and at Fill in, and its try uses it", ctx do
    AI.provider!(AI.stand_in!(), ctx.opts)
    view = open(ctx.admin, "?template=meeting_notes&step=2")
    need = ~s([data-testid="template-need-A model key"])

    assert said(view, need) =~ "Another job does its work: Default"
    refute has_element?(view, "[data-testid=template-needs-warning]")
    assert has_element?(view, "[data-testid=leave-guard][data-armed=false]")

    view |> element("[data-testid=template-mark-3]") |> render_click()
    questions = "[data-testid=template-questions] form"
    assert picked(view, questions) == ["job:default"]

    form = %{"name" => "Minutes", "project_id" => ctx.project.id}
    later = Map.put(form, "instead", %{"job_fast_cheap" => "later"})
    view |> element(questions) |> render_change(%{"form" => later})
    view |> element("[data-testid=template-mark-2]") |> render_click()
    assert said(view, need) =~ "The job &quot;Fast and cheap&quot; has no model on this site."
    assert has_element?(view, "[data-testid=template-needs-warning]")
    assert has_element?(view, "[data-testid=leave-guard][data-armed=true]")

    view |> element("[data-testid=template-mark-3]") |> render_click()
    back = Map.put(form, "instead", %{"job_fast_cheap" => "job:default"})
    view |> element(questions) |> render_submit(%{"form" => back})
    assert has_element?(view, "[data-testid=template-setup][data-step=\"4\"]")
    view |> element("[data-testid=template-next]") |> render_click()

    assert [%{template_try: true} = try] = made(ctx)
    refute "fast_cheap" in jobs(try)
  end
end
