# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.LoopCapTest do
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Workflow.Draft

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Loops"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  # "check" always holds, so its loop pipe sends the run back to it until the cap is used up
  defp draft(at_cap) do
    %{
      "meta" => %{"name" => "Loops"},
      "trigger" => %{"type" => "manual"},
      "groups" => [
        %{"key" => "check", "name" => "Check"},
        %{"key" => "ask", "name" => "Ask"}
      ],
      "steps" => [
        %{
          "id" => "check",
          "group" => "check",
          "type" => "condition",
          "name" => "Check",
          "settings" => %{"rules" => [%{"path" => "input.go", "op" => "empty"}]}
        },
        %{
          "id" => "ask",
          "group" => "ask",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go on?", "answered_by" => ["role:publisher"]}
        }
      ],
      "pipes" => [
        %{
          "from" => "check",
          "to" => "check",
          "on" => "true",
          "max_visits" => 2,
          "at_cap" => at_cap,
          "condition" => %{
            "value" => "steps.check.output.holds",
            "is" => "eq",
            "compared_with" => "true"
          }
        },
        %{"from" => "check", "to" => "ask", "on" => "true"}
      ]
    }
  end

  defp run!(ctx, draft) do
    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
    Oban.drain_queue(queue: :automation, with_recursion: true)
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  test "checks go back at most twice, then a person is asked", ctx do
    ref =
      :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_loop, :exhausted]])

    run = run!(ctx, draft("pipe"))

    assert run.state == :waiting
    assert run.current_step_id == "ask"
    assert run.data["visits"]["check"] == 3
    run_id = run.id

    assert_received {[:mishka_cms, :automation_loop, :exhausted], ^ref, _,
                     %{run_id: ^run_id, from: "pipe__1", to: "check", exhausted_to: "ask"}}
  end

  test "a loop whose cap fails the run fails it at its cap", ctx do
    run = run!(ctx, draft("fail"))
    assert run.state == :failed
    assert run.error =~ "limit"
  end

  test "a loop above the app's ceiling is refused on its pipe" do
    draft = put_in(draft("pipe"), ["pipes", Access.at(0), "max_visits"], 9)
    assert {:error, [%{pipe: 1} = error]} = Draft.compile(draft)
    assert error.message =~ "5"
  end
end
