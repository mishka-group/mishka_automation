# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunsPartsColumnTest do
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaAutomation.Test.Plugins.RunsParts,
    page: "automation.runs",
    kind: :column
end

defmodule MishkaAutomationWeb.RunsPartsRowActionTest do
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaAutomation.Test.Plugins.RunsParts,
    page: "automation.runs",
    kind: :row_action
end

defmodule MishkaAutomationWeb.RunsPartsFilterTest do
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaAutomation.Test.Plugins.RunsParts,
    page: "automation.runs",
    kind: :filter
end

defmodule MishkaAutomationWeb.RunsPartsTest do
  @moduledoc """
  Another extension adds to the Runs page (#29) a column, a filter, a row action and a header
  action (`MishkaAutomation.Test.Plugins.RunsParts`): each is drawn, the filter keeps the runs its
  plugin asks for and stays in the address, and the actions run their plugin's `handle`.
  """
  # serve_localhost!/1 caches the master site, and the plugins join global events.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCoreWeb.Live.Admin.PageParts

  @path "/admin/dashboard/automation/runs"

  @draft %{
    "meta" => %{"name" => "Weekly digest"},
    "trigger" => %{"type" => "manual"},
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait a bit",
        "settings" => %{"seconds" => 5}
      }
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    :ok = Installer.register!(MishkaAutomation.Test.Plugins.RunsParts, PageParts.event())

    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.RunsFilter,
        MishkaAutomation.Run.List.filters_event()
      )

    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = MishkaAutomation.create_project!(%{name: "Content"}, opts)

    workflow =
      %{project_id: project.id, draft: @draft}
      |> MishkaAutomation.create_workflow!(opts)
      |> MishkaAutomation.publish_workflow!(opts)

    runs =
      for label <- ["Telegram", "GitHub"] do
        %{workflow_id: workflow.id}
        |> MishkaAutomation.start_run!(opts)
        |> Ash.Seed.update!(%{state: :succeeded, started_by_label: label})
      end

    %{runs: runs}
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    render_async(view)
    view
  end

  test "the column, the row action and the header action are drawn and handled", ctx do
    view = open(ctx.conn, @path)

    assert has_element?(view, "[data-testid=runs-column-head]", "Channel")
    assert has_element?(view, "[data-testid=test-channel]", "Telegram")
    assert has_element?(view, "[data-testid=test-channel]", "GitHub")

    [first | _rest] = ctx.runs

    view
    |> element("[data-testid=run-row-action][phx-value-id='#{first.id}']")
    |> render_click()

    assert render(view) =~ "Flagged #{first.id}"

    view |> element("[data-testid='runs-header-test.sync']") |> render_click()
    assert render(view) =~ "Synced"
  end

  test "the filter keeps the runs its plugin asks for, and stays in the address", ctx do
    view = open(ctx.conn, @path)

    view
    |> form("#runs-selects")
    |> render_change(%{"_target" => ["test.channel"], "test.channel" => "Telegram"})

    assert_patch(view, @path <> "?test.channel=Telegram")
    render_async(view)

    assert has_element?(view, "[data-testid=test-channel]", "Telegram")
    refute has_element?(view, "[data-testid=test-channel]", "GitHub")

    view = open(ctx.conn, @path <> "?test.channel=Telegram")
    refute has_element?(view, "[data-testid=test-channel]", "GitHub")
    assert has_element?(view, "[data-testid=runs-clear]")
  end
end
