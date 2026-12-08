# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PeoplePageTest do
  @moduledoc """
  People (#32) and one person (#62): the table lists the site's people with their roles, what
  they made and the cards waiting for them, a page at a time, kept by words, project and kind; a
  site admin reads only their site, a master the site picked or every site with its name, and a
  master is "a master" to a site's people; the reader's own row says "You". Give access, a role's
  Edit and Remove from Automation each have Undo, and a person of another site is not here.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{People, ProjectMember, Removal, Wait}
  alias MishkaAutomation.People.AccessForm
  alias MishkaAutomationWeb.People.Page
  alias MishkaCmsCore.Accounts.AdminSite

  @path "/admin/dashboard/automation/people"
  @workflow "admin:dashboard:automation:workflow"

  setup :serve_localhost!

  setup %{site: site} do
    %{admin: admin, workflow: workflow} = live_workflow(%{"type" => "manual"}, site: site)
    %{admin: admin, workflow: workflow, project_id: workflow.project_id}
  end

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp open(conn, path \\ @path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    view
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end

  defp person!(ctx, role \\ :runner, may_answer \\ false, site \\ nil) do
    site = site || ctx.site
    person = create_user_with_permissions!([@workflow], site_id: site.id)

    if role do
      {:ok, _saved} =
        AccessForm
        |> Ash.Changeset.for_create(
          :save,
          %{user_id: person.id, project_id: ctx.project_id, role: role, may_answer: may_answer},
          actor: ctx.admin,
          tenant: site.id
        )
        |> Ash.create()
    end

    person
  end

  defp card!(ctx, asked) do
    run =
      start_run!(%{workflow_id: ctx.workflow.id}, actor: ctx.admin, tenant: ctx.site.id)

    Wait
    |> Ash.Changeset.for_create(
      :open,
      %{
        run_id: run.id,
        step_id: "ask",
        kind: :decision,
        decision: %{
          "kind" => "approval",
          "prompt" => "Send the newsletter",
          "answered_by" => asked
        }
      },
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp name(user), do: People.display(user.email)

  describe "the table" do
    test "lists the site's people with their roles and cards, the reader as You", ctx do
      runner = person!(ctx, :runner, true)
      quiet = person!(ctx, :viewer)
      card!(ctx, ["role:runner"])

      view = open(as(ctx.admin))
      rows = texts(view, "[data-testid=people-row]")

      assert Enum.any?(rows, &(&1 =~ "You" and &1 =~ "Owner of the site"))
      assert Enum.any?(rows, &(&1 =~ name(runner) and &1 =~ "1 waiting"))
      assert Enum.any?(rows, &(&1 =~ name(quiet) and &1 =~ "cannot answer"))

      assert has_element?(view, "[data-testid=people-wait]", "Send the newsletter")
      assert has_element?(view, "[data-testid=people-stat-waiting] [data-role=value]", "1")
      assert has_element?(view, "[data-testid=people-role-viewer]", "1 person")
    end

    test "is kept by kind and by words, and says so when nobody matches", ctx do
      approver = person!(ctx, :runner, true)
      viewer = person!(ctx, :viewer)

      view = open(as(ctx.admin), @path <> "?kind=approvers")
      rows = texts(view, "[data-testid=people-row]")
      assert Enum.any?(rows, &(&1 =~ name(approver)))
      refute Enum.any?(rows, &(&1 =~ name(viewer)))

      view = open(as(ctx.admin), @path <> "?q=nobody-like-this")
      assert has_element?(view, "[data-testid=people-empty]", "nobody-like-this")
      view |> element("[data-testid=people-clear]") |> render_click()
      assert_patch(view, @path)
    end

    test "is read a page at a time", ctx do
      for _ <- 1..11, do: person!(ctx)

      view = open(as(ctx.admin))
      assert length(texts(view, "[data-testid=people-row]")) == 10
      assert has_element?(view, "[data-testid=people-foot]", "10 of 12 people")

      view |> element("[data-testid=people-more]") |> render_click()
      render_async(view)
      assert length(texts(view, "[data-testid=people-row]")) == 12
      refute has_element?(view, "[data-testid=people-more]")
    end

    test "with nobody waited on says so", ctx do
      view = open(as(ctx.admin))
      assert has_element?(view, "[data-testid=people-waits-empty]")
    end
  end

  describe "who reads whom" do
    setup do
      other = create_site!(name: "shop")
      %{admin: there, workflow: workflow} = live_workflow(%{"type" => "manual"}, site: other)
      %{other: other, there: there, there_workflow: workflow}
    end

    test "a site admin reads only their site; a master on All sites every site with its name",
         ctx do
      view = open(as(ctx.admin))
      refute Enum.any?(texts(view, "[data-testid=people-row]"), &(&1 =~ name(ctx.there)))

      view = open(ctx.conn)
      rows = texts(view, "[data-testid=people-row]")
      assert Enum.any?(rows, &(&1 =~ name(ctx.there) and &1 =~ "shop"))
      assert Enum.any?(rows, &(&1 =~ name(ctx.admin)))
    end

    test "a master on a picked site reads that site alone", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      :ok = AdminSite.keep(master, ctx.site.id)

      rows = master |> as() |> open() |> texts("[data-testid=people-row]")
      assert Enum.any?(rows, &(&1 =~ name(ctx.admin)))
      refute Enum.any?(rows, &(&1 =~ name(ctx.there)))
    end

    test "a master who acted on the site is a master to its people", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])

      {:ok, _run} =
        MishkaAutomation.Scope.create(
          MishkaAutomation.Run,
          :start,
          %{workflow_id: ctx.workflow.id},
          master,
          ctx.site.id
        )

      rows = ctx.admin |> as() |> open() |> texts("[data-testid=people-row]")
      assert Enum.any?(rows, &(&1 =~ "a master" and &1 =~ "A master of every site"))
      refute Enum.any?(rows, &(&1 =~ name(master)))
    end

    test "a person of another site is not here", ctx do
      view = open(as(ctx.admin), @path <> "/" <> ctx.there.id)
      assert has_element?(view, "[data-testid=person-not-found]")
    end
  end

  describe "Give access" do
    test "gives a person a role, opens them from its toast, and Undo takes it away", ctx do
      newcomer = create_user_with_permissions!([@workflow], site_id: ctx.site.id)
      view = open(as(ctx.admin))

      view |> element("[data-testid=people-give]") |> render_click()

      send(
        view.pid,
        {:form_saved, :create, saved(ctx, %{user_id: newcomer.id, role: :editor})}
      )

      render_async(view)
      assert has_element?(view, "[data-testid=people-row]", name(newcomer))
      assert render(view) =~ "has a role in Automation now"

      send(view.pid, {:toast_undo, {:access, last_saved()}})
      render_async(view)
      refute member(ctx, newcomer)
    end
  end

  defp saved(ctx, params) do
    {:ok, saved} =
      AccessForm
      |> Ash.Changeset.for_create(:save, Map.put(params, :project_id, ctx.project_id),
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.create()

    Process.put(:last_saved, saved)
    saved
  end

  defp last_saved, do: Process.get(:last_saved)

  defp member(ctx, person) do
    ProjectMember
    |> Ash.Query.filter(user_id == ^person.id and project_id == ^ctx.project_id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  describe "one person" do
    test "shows their roles, the cards they have to answer and what they did", ctx do
      runner = person!(ctx, :runner, true)
      card!(ctx, ["role:runner"])

      view = open(as(ctx.admin), @path <> "/" <> runner.id)
      assert has_element?(view, "[data-testid=person-head]", name(runner))
      assert has_element?(view, "[data-testid=person-role]", "Runner")
      assert has_element?(view, "[data-testid=person-card]", "Send the newsletter")
      assert has_element?(view, "[data-testid=person-extras]", "Answers the cards of 1 project")

      view |> element("[data-testid=person-tabs-made]") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=person-made-empty]")

      view |> element("[data-testid=person-tabs-activity]") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=person-no-acts]")
    end

    test "the reader's own page says You, and lists what they made and did", ctx do
      view = open(as(ctx.admin), @path <> "/" <> ctx.admin.id)
      assert has_element?(view, "[data-testid=person-head] h1", "You")

      view |> element("[data-testid=person-tabs-made]") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=person-made-row]", ctx.workflow.name)
    end

    test "a role with its cards off says so; Edit's save turns them on, Undo back off", ctx do
      quiet = person!(ctx, :runner, false)
      view = open(as(ctx.admin), @path <> "/" <> quiet.id)
      assert has_element?(view, "[data-testid=person-role] [data-role=no-cards]")

      view |> element("[data-testid=person-role-edit]") |> render_click()

      send(
        view.pid,
        {:form_saved, :create, saved(ctx, %{user_id: quiet.id, role: :runner, may_answer: true})}
      )

      render_async(view)
      refute has_element?(view, "[data-testid=person-role] [data-role=no-cards]")

      send(view.pid, {:toast_undo, {:access, last_saved()}})
      render_async(view)
      assert has_element?(view, "[data-testid=person-role] [data-role=no-cards]")
    end

    test "Remove asks why, takes the roles away, and Give the roles back returns them", ctx do
      leaver = person!(ctx, :editor, true)
      view = open(as(ctx.admin), @path <> "/" <> leaver.id)

      view |> element("[data-testid=person-remove]") |> render_click()
      render_submit(view, "question_confirm", %{"reason" => "Left the team"})
      render_async(view)

      assert has_element?(view, "[data-testid=person-gone]")
      assert has_element?(view, "[data-testid=person-no-roles]")
      refute member(ctx, leaver)

      view |> element("[data-testid=person-give-back]") |> render_click()
      render_async(view)
      refute has_element?(view, "[data-testid=person-gone]")
      assert %{role: :editor, may_answer: true} = member(ctx, leaver)

      [removal] =
        Removal
        |> Ash.Query.filter(user_id == ^leaver.id)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert removal.reason == "Left the team"
      assert removal.given_back_at
    end

    test "the owner of the site cannot be removed", ctx do
      owner =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      card!(ctx, ["user:" <> owner.id])

      view = open(as(ctx.admin), @path <> "/" <> owner.id)
      view |> element("[data-testid=person-remove]") |> render_click()
      assert render(view) =~ Removal.owner_text()
    end

    test "Activity reads the same 30 days its counts do, each entry with a readable reference",
         ctx do
      runner = person!(ctx, :runner, true)
      run = start_run!(%{workflow_id: ctx.workflow.id}, actor: runner, tenant: ctx.site.id)
      person = %{id: runner.id}
      now = DateTime.utc_now()
      later = DateTime.add(now, 31, :day)

      assert %{entries: [entry]} = Page.activity(person, ctx.site.id, "all", 0, now)
      assert entry.ref == "Run ##{run.number}"
      assert Page.activity_counts(person, ctx.site.id, now)["all"] == 1

      assert %{entries: []} = Page.activity(person, ctx.site.id, "all", 0, later)
      assert Page.activity_counts(person, ctx.site.id, later)["all"] == 0
    end
  end
end
