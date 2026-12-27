# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.SheetTabsTest do
  @moduledoc """
  The workflow builder's History sheet: the Drafts and Versions tabs Automation adds on
  `builder:sheet:tabs`, and a named draft saved through the builder's own "Save a named draft".
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Hooks.BuilderSheetTabs
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main", "x" => 40, "y" => 40}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 1}
      }
    ],
    "metadata" => %{"placed" => true}
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("sheet@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Sheet", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{admin: admin, workflow: workflow}
  end

  # A broadcast reaches the table through the kind's forwarder, and the table reads the rows it
  # names in a burst of its own: each render waits for the messages sent before it.
  defp settle(view) do
    render(view)
    render(view)
    render_async(view)
  end

  defp versions(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=builder-version-row]")
    |> Enum.map(fn row ->
      number = row |> LazyHTML.query(".font-bold") |> Enum.at(0) |> LazyHTML.text()
      live? = row |> LazyHTML.query("[data-testid=builder-version-live]") |> Enum.any?()
      {number |> unmarked() |> String.trim(), live?}
    end)
  end

  test "the two tabs are the workflow editor's only, the drafts one keeps named drafts" do
    [drafts, versions] = BuilderSheetTabs.entries()

    assert {drafts.key, drafts.config} == {"drafts", %{drafts: true}}
    assert versions.key == "versions"
    assert drafts.editors == ["automation.workflow"]
    refute MishkaCmsCore.Builder.Descriptor.for_editor?(drafts, "page")
  end

  test "a site admin reads who saved a named draft", %{site: site, workflow: workflow} do
    [one, other] =
      for _person <- 1..2,
          do: create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)

    MishkaAutomation.WorkflowDraft
    |> MishkaAutomation.Scope.create(
      :save_as,
      %{workflow_id: workflow.id, name: "Theirs", draft: @draft},
      other,
      site.id
    )

    {:ok, view, _html} =
      live(log_in(build_conn_for_host(), one), Routes.builder_path(workflow.id))

    render_click(view, "open_sheet", %{"tab" => "drafts"})
    render_async(view)

    assert has_element?(
             view,
             "[data-testid=builder-draft-row]",
             MishkaAutomation.People.display(other)
           )
  end

  test "a named draft saved from the builder shows in the Drafts tab", %{
    conn: conn,
    admin: admin,
    site: site,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    render_click(view, "draft_save_as", %{"name" => "Before the loop"})

    assert [%{name: "Before the loop"}] =
             MishkaAutomation.named_drafts!(workflow.id, actor: admin, tenant: site.id)

    render_click(view, "open_sheet", %{"tab" => "drafts"})
    render_async(view)
    assert has_element?(view, "[data-testid=builder-draft-row]", "Before the loop")

    render_click(view, "draft_save_as", %{"name" => "Before the loop"})
    assert has_element?(view, "#pb-kind-draft-clash")

    render_click(view, "open_sheet", %{"tab" => "versions"})
    assert has_element?(view, "[data-testid=builder-versions-tab]")
    assert render_async(view) =~ "Not published yet"
  end

  test "a roll back from the Versions tab updates the publish button and the pill at once", %{
    conn: conn,
    admin: admin,
    site: site,
    workflow: workflow
  } do
    opts = [actor: admin, tenant: site.id]
    start_run!(%{workflow_id: workflow.id, sandbox: true}, opts)
    {:ok, live} = MishkaAutomation.go_live(workflow, %{note: "One"}, opts)
    {:ok, _live} = MishkaAutomation.go_live(live, %{note: "Two"}, opts)

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    assert unmarked(view |> element("#pb-kind-stage-pill") |> render()) =~ "v2 live"

    render_click(view, "open_sheet", %{"tab" => "versions"})
    render_async(view)
    view |> element("[data-testid=builder-version-roll-back]") |> render_click()

    view
    |> form("[data-testid=builder-roll-back-ask] form", %{"form" => %{"reason" => "Two broke it"}})
    |> render_submit()

    render(view)
    render_async(view)
    assert unmarked(view |> element("#pb-kind-stage-pill") |> render()) =~ "v3 live"
  end

  test "a version published elsewhere comes into the Versions tab, and Live moves to it", %{
    conn: conn,
    admin: admin,
    site: site,
    workflow: workflow
  } do
    opts = [actor: admin, tenant: site.id]
    start_run!(%{workflow_id: workflow.id, sandbox: true}, opts)
    {:ok, live} = MishkaAutomation.go_live(workflow, %{note: "One"}, opts)

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    render_click(view, "open_sheet", %{"tab" => "versions"})
    render_async(view)
    assert versions(view) == [{"v1", true}]

    {:ok, _live} = MishkaAutomation.go_live(live, %{note: "Two"}, opts)
    settle(view)
    assert versions(view) == [{"v2", true}, {"v1", false}]
  end

  test "a master on All sites reads the master who published a version by name", %{
    conn: conn,
    site: site,
    workflow: workflow
  } do
    publisher = create_admin("lena.fischer@example.com")
    opts = [actor: publisher, tenant: site.id]
    start_run!(%{workflow_id: workflow.id, sandbox: true}, opts)
    {:ok, _live} = MishkaAutomation.go_live(workflow, %{note: "One"}, opts)

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    render_click(view, "open_sheet", %{"tab" => "versions"})
    render_async(view)

    assert has_element?(view, "[data-testid=builder-version-row]", "Lena Fischer")
    refute has_element?(view, "[data-testid=builder-version-row]", "someone")
  end
end
