# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.StepLogsTest do
  use MishkaAutomation.DataCase, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomationWeb.Builder.StepLogs

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      MishkaAutomation.create_workflow!(%{name: "Logs", project_id: project.id},
        actor: admin,
        tenant: site.id
      )

    %{
      admin: admin,
      workflow: workflow,
      stranger:
        create_user_with_permissions!(["admin:dashboard:automation:*"],
          site_id: create_site!().id
        )
    }
  end

  defp render(workflow, actor) do
    render_component(StepLogs,
      id: "logs",
      step: %{id: "fetch"},
      session: %{resource_id: workflow.id},
      current_user: actor
    )
  end

  test "a step that never ran says so, with its numbers empty", %{
    workflow: workflow,
    admin: admin
  } do
    html = render(workflow, admin)
    assert html =~ "This step has not run yet."
    assert html =~ "0/0"
  end

  test "another site's admin reads no logs of this workflow", %{
    workflow: workflow,
    stranger: stranger
  } do
    html = render(workflow, stranger)
    refute html =~ "step-log-row\" id"
    assert html =~ "This step has not run yet."
  end
end
