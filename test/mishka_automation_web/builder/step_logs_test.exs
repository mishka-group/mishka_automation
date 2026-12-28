# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.StepLogsTest do
  use MishkaAutomation.Test.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomationWeb.Builder.StepLogs
  alias MishkaAutomationWeb.Routes

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Logs", project_id: project.id},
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

  test "the numbers say which tries they count once there are more than the page shows", %{
    workflow: workflow,
    admin: admin
  } do
    run =
      Ash.Seed.seed!(MishkaAutomation.Run, %{
        site_id: workflow.site_id,
        workflow_id: workflow.id,
        number: 75_865
      })

    tried = fn attempt ->
      Ash.Seed.seed!(MishkaAutomation.StepRun, %{
        site_id: workflow.site_id,
        run_id: run.id,
        step_id: "fetch",
        type: "http",
        attempt: attempt,
        state: if(attempt == 1, do: :failed, else: :succeeded),
        key: "fetch:1",
        execution_id: "#{run.id}:fetch:1:#{attempt}",
        inserted_at: DateTime.add(run.inserted_at, attempt)
      })
    end

    Enum.each(1..10, tried)
    html = render(workflow, admin)
    assert html =~ "9/10"
    refute html =~ "step-logs-of"
    refute html =~ "Cost a run"

    links = html |> LazyHTML.from_fragment() |> LazyHTML.query("[data-testid=step-log-run]")
    assert Enum.uniq(LazyHTML.attribute(links, "href")) == [Routes.run_path(run.id)]
    assert links |> Enum.at(0) |> LazyHTML.text() |> unmarked() == "run #75,865"

    tried.(11)
    html = render(workflow, admin)
    assert html =~ "10/10"
    assert unmarked(html) =~ "Of its latest 10 tries."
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
