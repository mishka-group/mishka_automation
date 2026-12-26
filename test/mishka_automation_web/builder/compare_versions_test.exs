# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.CompareVersionsTest do
  @moduledoc """
  "Compare two versions" in the builder's Versions tab: pick two published versions and read what
  changed between them, field by field, for a master and for a site admin, and nothing for a person who
  may not read the workflow.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Builder.CompareVersions
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @wait %{
    "id" => "wait",
    "group" => "main",
    "type" => "delay",
    "name" => "Wait",
    "settings" => %{"seconds" => 1}
  }

  @draft %{
    "meta" => %{"name" => "Compare"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main", "x" => 40, "y" => 40}],
    "steps" => [@wait],
    "metadata" => %{"placed" => true}
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("compare@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)
    opts = [actor: admin, tenant: site.id]
    workflow = create_workflow!(%{name: "Compare", project_id: project.id, draft: @draft}, opts)

    one = MishkaAutomation.publish_workflow!(workflow, %{note: "One"}, opts)

    newer =
      Map.put(@draft, "steps", [
        put_in(@wait, ["settings", "seconds"], 5),
        %{
          "id" => "rest",
          "group" => "main",
          "type" => "delay",
          "name" => "Rest",
          "settings" => %{"seconds" => 2}
        }
      ])

    drafted = MishkaAutomation.save_draft!(one, newer, opts)
    MishkaAutomation.publish_workflow!(drafted, %{note: "Two"}, opts)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{admin: admin, workflow: workflow, opts: opts, project: project}
  end

  defp open_versions(conn, workflow) do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    render_click(view, "open_sheet", %{"tab" => "versions"})
    render_async(view)
    view
  end

  defp compare(view) do
    [target] =
      view
      |> element("[data-testid=builder-versions-compare-submit]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.attribute("form")

    assert has_element?(view, "form##{target}")

    view
    |> form("[data-testid=builder-versions-compare] form")
    |> render_submit()

    view |> element("[data-testid=builder-versions-compared]") |> render()
  end

  test "a master compares the version before the newest with the newest, field by field",
       %{conn: conn, workflow: workflow} do
    view = open_versions(conn, workflow)

    assert has_element?(
             view,
             "[data-testid=builder-versions-compare]",
             words("Compare two versions")
           )

    compared = compare(view)
    assert unmarked(compared) =~ "From v1 to v2"
    assert unmarked(compared) =~ "Step added: Rest"
    refute unmarked(compared) =~ "removed"

    # The changed step says its field in the words of its form, with the value on both versions.
    changed = "[data-testid=builder-versions-compared] [data-testid=version-change]"
    assert [wait] = for(li <- all(view, changed), li =~ "Step changed: Wait", do: li)
    assert wait =~ "Wait for (seconds)v11v25"
  end

  test "a roll back from the tab moves the draft's stamp, and the open builder takes it and saves after",
       %{conn: conn, workflow: workflow, site: site, admin: admin} do
    view = open_versions(conn, workflow)
    [_newest, oldest] = versions_of(workflow, admin, site)
    before = Ash.get!(MishkaAutomation.Workflow, workflow.id, action: :read_any, actor: admin)

    view
    |> element("[data-testid=builder-version-roll-back][phx-click*='#{oldest}']")
    |> render_click()

    view
    |> form("[data-testid=builder-roll-back-ask] form", %{"form" => %{"reason" => "Too slow"}})
    |> render_submit()

    render_async(view)
    rolled = Ash.get!(MishkaAutomation.Workflow, workflow.id, action: :read_any, actor: admin)
    session = MishkaAutomation.Test.EditorSession.session(workflow)

    assert rolled.draft_revision > before.draft_revision
    assert elem(session.stamp, 0) == rolled.draft_revision
    refute session.dirty?
    assert Enum.map(session.document.nodes, & &1.id) -- ["trigger"] == ["wait"]
    assert Enum.map(rolled.draft["steps"], & &1["id"]) == ["wait"]
    refute render(view) =~ "Someone saved a newer draft"
  end

  test "the pickers keep the two versions picked after Compare", %{
    conn: conn,
    workflow: workflow,
    site: site,
    admin: admin
  } do
    view = open_versions(conn, workflow)
    [newest, oldest] = versions_of(workflow, admin, site)

    pick(view, "older", newest, "v2 · Two")
    assert unmarked(compare(view)) =~ "v2 and v2 are the same."

    assert picked(view, "older") == newest
    assert picked(view, "newer") == newest

    pick(view, "older", oldest, "v1 · One")
    assert unmarked(compare(view)) =~ "From v1 to v2"
    assert picked(view, "older") == oldest
    assert picked(view, "newer") == newest
  end

  test "From newer than To compares in the picked order and says it reads backwards", %{
    conn: conn,
    workflow: workflow,
    site: site,
    admin: admin
  } do
    view = open_versions(conn, workflow)
    [newest, oldest] = versions_of(workflow, admin, site)

    pick(view, "older", newest, "v2 · Two")
    pick(view, "newer", oldest, "v1 · One")
    compared = compare(view)

    assert unmarked(compared) =~ "From v2 to v1"
    assert unmarked(compared) =~ "Step removed: Rest"

    assert has_element?(
             view,
             "[data-testid=builder-versions-backwards]",
             words("v2 is newer than v1")
           )

    assert picked(view, "older") == newest
    assert picked(view, "newer") == oldest

    pick(view, "older", oldest, "v1 · One")
    pick(view, "newer", newest, "v2 · Two")
    compare(view)
    refute has_element?(view, "[data-testid=builder-versions-backwards]")
  end

  defp all(view, selector) do
    for li <- view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector),
        do: li |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")
  end

  defp pick(view, field, id, label) do
    view
    |> element("[data-testid=builder-versions-compare] [id^=search-select-][id$=-#{field}]")
    |> render_hook("relation_select", %{"filter" => field, "id" => id, "label" => label})
  end

  defp picked(view, field) do
    [value] =
      view
      |> element("[data-testid=builder-versions-compare] input[name='form[#{field}]']")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.attribute("value")

    value
  end

  test "a site admin compares too, and the same version twice says they are the same",
       %{site: site, workflow: workflow} do
    admin = create_admin("site-compare@example.com", site.id)
    conn = log_in(build_conn_for_host(), admin)
    view = open_versions(conn, workflow)

    assert unmarked(compare(view)) =~ "Step added: Rest"

    [newest | _older] = versions_of(workflow, admin, site)

    {:ok, same} =
      CompareVersions
      |> Ash.Changeset.for_create(
        :compare,
        %{workflow_id: workflow.id, older: newest, newer: newest},
        actor: admin
      )
      |> Ash.create()

    assert same.changes == []
    assert same.older_number == 2
  end

  test "a person who may not read the workflow compares nothing", %{
    site: site,
    workflow: workflow
  } do
    other = create_admin("other-site@example.com", create_site!().id)
    [newest, oldest] = versions_of(workflow, create_admin("reader@example.com"), site)

    assert {:error, _refused} =
             CompareVersions
             |> Ash.Changeset.for_create(
               :compare,
               %{workflow_id: workflow.id, older: oldest, newer: newest},
               actor: other
             )
             |> Ash.create()
  end

  defp versions_of(workflow, actor, site) do
    workflow.id
    |> MishkaAutomation.list_versions!(actor: actor, tenant: site.id)
    |> Enum.map(& &1.id)
  end
end
