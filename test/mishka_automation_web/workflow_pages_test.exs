# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.WorkflowTabs do
  @moduledoc false
  use Phoenix.Component

  def call(%{page: "automation.workflow", kind: :tab, parts: parts} = data) do
    tab = %{
      key: "test_extension.notes",
      label: "Notes",
      order: 50,
      render: {__MODULE__, :draw},
      count: {__MODULE__, :count}
    }

    {:reply, %{data | parts: parts ++ [tab]}}
  end

  def call(data), do: {:reply, data}

  def draw(assigns), do: ~H(<p data-testid="notes-tab">{@record.name}</p>)

  def count(_workflow), do: 3
end

defmodule MishkaAutomationWeb.WorkflowPagesTest do
  @moduledoc """
  Every workflow page is routed, gated by its area and drawn: an admin opens each one with its
  head, a person without its area is refused, a record that is not there (or of another site)
  says so with the way back, and another extension's tab is drawn on One workflow.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node; the
  # tab plugin rebuilds a global event.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCoreWeb.Live.Admin.PageParts

  @root "/admin/dashboard/automation"

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "main",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"url" => "https://example.com"}
      }
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Content"}, actor: admin, tenant: site.id)
    opts = [actor: admin, tenant: site.id]

    workflow =
      create_workflow!(
        %{project_id: project.id, draft: Map.put(@draft, "meta", %{"name" => "Weekly digest"})},
        opts
      )

    run = start_run!(%{workflow_id: workflow.id, sandbox: true}, opts)
    %{workflow: workflow, run: run, admin: admin}
  end

  defp trail(view),
    do:
      view
      |> element("[data-testid=page-trail], [data-testid=page-crumbs]")
      |> render()
      |> strip()

  defp strip(html), do: html |> String.replace(~r/<[^>]*>/, "") |> String.replace(~r/\s+/, " ")

  test "an admin opens every workflow page, each with its head and trail", ctx do
    pages = [
      {"/workflows/#{ctx.workflow.id}", "workflow-page", "Weekly digest", "Workflows · Content"},
      {"/runs", "runs-page", "Runs", "Workflows · Runs"},
      {"/runs/#{ctx.run.id}", "run-page", "Run #1", "Weekly digest · Run"},
      {"/decisions", "decisions-page", "Decisions", "Automation · Decisions"},
      {"/templates", "templates-page", "Templates", "Workflows · Templates"},
      {"/library", "automation-library-page", "Steps, tools and skills", "Automation · Library"},
      {"/library/steps/http", "step-type-page", "", "Library · Step type"},
      {"/settings", "automation-settings-page", "Settings", "Automation · Settings"}
    ]

    for {path, testid, title, trail} <- pages do
      {:ok, view, _html} = live(ctx.conn, @root <> path)

      assert has_element?(view, "[data-testid=#{testid}]"), path
      assert has_element?(view, "h1", words(title)), path
      assert unmarked(trail(view)) =~ trail, path
    end
  end

  test "every Automation page has the Live button in its head, and pausing shows the band", ctx do
    paths = [
      "",
      "/control",
      "/workflows",
      "/workflows/#{ctx.workflow.id}",
      "/runs",
      "/runs/#{ctx.run.id}",
      "/decisions",
      "/templates",
      "/trust",
      "/library",
      "/library/steps/http",
      "/settings",
      "/people",
      "/people/#{ctx.admin.id}",
      "/projects"
    ]

    # A provider is one site's: its page opens for the site's admin, the master on All sites is
    # asked to pick a site.
    model_provider!("anthropic", [], actor: ctx.admin, tenant: ctx.site.id)
    site_conn = log_in(build_conn_for_host(), ctx.admin)

    for {conn, path} <-
          Enum.map(paths, &{ctx.conn, &1}) ++ [{site_conn, "/settings/providers/anthropic"}] do
      {:ok, view, _html} = live(conn, @root <> path)
      drawn_head(view)

      assert has_element?(view, "#page-live-off.hidden", "Reconnecting"), path
      view |> element("[data-testid=page-live]") |> render_click()
      assert has_element?(view, "[data-testid=page-live][aria-pressed=false]"), path
      assert has_element?(view, "[data-testid=page-live-band]"), path
      view |> element("[data-testid=page-live-band-resume]") |> render_click()
      refute has_element?(view, "[data-testid=page-live-band]"), path
      assert has_element?(view, "[data-testid=page-live][aria-pressed=true]"), path
    end
  end

  # Most pages draw their head before their reads end, so none is waited for; a page that names its
  # record there waits for that one read, the only one running before the head is drawn.
  defp drawn_head(view),
    do: if(!has_element?(view, "[data-testid=page-live]"), do: render_async(view))

  test "a record that is not there, or of another site, says so with the way back", ctx do
    for {path, testid, back} <- [
          {"/workflows/#{Ash.UUID.generate()}", "workflow-page", "/workflows"},
          {"/workflows/not-an-id", "workflow-page", "/workflows"},
          {"/runs/#{Ash.UUID.generate()}", "run-page", "/runs"},
          {"/library/steps/NOPE", "step-type-page", "/library"}
        ] do
      {:ok, view, _html} = live(ctx.conn, @root <> path)

      assert has_element?(view, "[data-testid=#{testid}] [data-testid=not-here]"), path
      assert has_element?(view, ~s([data-testid=not-here-back][href="#{@root <> back}"])), path
    end

    other = create_site!()
    owner = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    theirs_opts = [actor: owner, tenant: other.id]
    project = create_project!(%{name: "Theirs"}, theirs_opts)

    theirs =
      create_workflow!(
        %{project_id: project.id, draft: Map.put(@draft, "meta", %{"name" => "Theirs"})},
        theirs_opts
      )

    conn = narrow_conn(ctx.site, ["admin:dashboard:automation:*"])
    {:ok, view, _html} = live(conn, "#{@root}/workflows/#{theirs.id}")
    assert has_element?(view, "[data-testid=not-here]")
  end

  test "a person without a page's area is refused it", ctx do
    workflow_only = narrow_conn(ctx.site, ["admin:dashboard:automation:workflow"])
    assert {:error, {:redirect, _}} = live(workflow_only, "#{@root}/settings")
    assert {:ok, _view, _html} = live(workflow_only, "#{@root}/runs")

    blog = narrow_conn(ctx.site, ["admin:dashboard:blog:post"])

    for path <- [
          "/workflows/#{ctx.workflow.id}",
          "/runs",
          "/decisions",
          "/templates",
          "/library/steps/http"
        ] do
      assert {:error, {:redirect, _}} = live(blog, @root <> path), path
    end

    settings_only = narrow_conn(ctx.site, ["admin:dashboard:automation:settings"])
    assert {:ok, _view, _html} = live(settings_only, "#{@root}/settings")
  end

  test "another extension's tab is drawn on One workflow, with its count, from the address",
       ctx do
    Installer.register!(MishkaAutomation.Test.WorkflowTabs, PageParts.event())

    {:ok, view, _html} =
      live(ctx.conn, "#{@root}/workflows/#{ctx.workflow.id}?tab=test_extension.notes")

    assert has_element?(view, "[data-testid=record-tabs-test_extension\\.notes-count]", "3")
    assert has_element?(view, "[data-testid=notes-tab]", "Weekly digest")

    {:ok, view, _html} = live(ctx.conn, "#{@root}/workflows/#{ctx.workflow.id}?tab=nope")
    assert has_element?(view, "[data-testid=workflow-overview]")
  end
end
