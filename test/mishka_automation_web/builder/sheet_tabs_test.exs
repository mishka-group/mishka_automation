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

  alias MishkaAutomation.Plugins.BuilderSheetTabs
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "trigger" => %{"type" => "manual"},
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
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      MishkaAutomation.create_workflow!(%{name: "Sheet", project_id: project.id, draft: @draft},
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

  test "the two tabs are the workflow editor's only, the drafts one keeps named drafts" do
    [drafts, versions] = BuilderSheetTabs.entries()

    assert {drafts.key, drafts.config} == {"drafts", %{drafts: true}}
    assert versions.key == "versions"
    assert drafts.editors == ["automation.workflow"]
    refute MishkaCmsCore.Builder.Descriptor.for_editor?(drafts, "page")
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
end
