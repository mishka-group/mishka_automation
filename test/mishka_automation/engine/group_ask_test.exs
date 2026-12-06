# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.GroupAskTest do
  # `register!/2` rebuilds a global event; the app config is changed.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Test.Work
  alias MishkaCmsCore.Test.Installer

  @workflow "admin:dashboard:automation:workflow"

  setup do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.WorkSteps,
        MishkaAutomation.Plugins.event(:step_types)
      )

    Work.reset()
    on_exit(fn -> Application.delete_env(:mishka_automation, :loops) end)
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Ask"}, actor: admin, tenant: site.id)
    publisher = create_user_with_permissions!([@workflow], site_id: site.id)

    MishkaAutomation.add_member!(
      %{project_id: project.id, user_id: publisher.id, role: :publisher},
      actor: admin,
      tenant: site.id
    )

    %{site: site, admin: admin, project: project, publisher: publisher}
  end

  defp opts(ctx, actor \\ nil), do: [actor: actor || ctx.admin, tenant: ctx.site.id]

  defp work(id, group),
    do: %{
      "id" => id,
      "type" => "test.work",
      "name" => id,
      "group" => group,
      "retry" => %{"max_attempts" => 1}
    }

  defp run!(ctx, items) do
    draft = %{
      "meta" => %{"name" => "Ask"},
      "trigger" => %{"type" => "manual"},
      # no run time limit, so the card keeps its own 72 hours
      "limits" => %{"max_run_seconds" => 0},
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => %{"items" => "input.items", "retry" => %{"then" => "ask"}}
        },
        %{"key" => "after", "name" => "After"}
      ],
      "steps" => [work("get", "each"), work("last", "after")],
      "pipes" => [%{"from" => "each", "to" => "after"}]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    run =
      MishkaAutomation.start_run!(
        %{workflow_id: workflow.id, input: %{"items" => items}},
        opts(ctx)
      )

    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp card(ctx, run) do
    ctx
    |> opts()
    |> MishkaAutomation.list_waits!()
    |> Enum.find(&(&1.run_id == run.id and &1.state == :open))
  end

  defp answer!(ctx, run, answer) do
    ctx
    |> card(run)
    |> MishkaAutomation.answer_wait!(answer, opts(ctx, ctx.publisher))

    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  test "a failed group asks a person, who may try it again", ctx do
    run = run!(ctx, [%{"fail_once" => "x"}])
    assert run.state == :waiting
    assert run.asked

    card = card(ctx, run)
    assert card.decision["kind"] == "recover"
    assert card.decision["answered_by"] == ["role:publisher"]
    assert DateTime.diff(card.until, DateTime.utc_now(), :hour) in 71..72

    run = answer!(ctx, run, %{"answer" => "again"})
    assert run.state == :succeeded
    assert run.data["steps"]["last"]["outcome"] == "ok"
  end

  test "carry on goes on past the failed group", ctx do
    run = ctx |> run!([%{"fail" => true}]) |> then(&answer!(ctx, &1, %{"answer" => "carry_on"}))
    assert run.state == :succeeded
    assert run.data["steps"]["last"]["outcome"] == "ok"
  end

  test "stop fails the run with the person's note", ctx do
    run = run!(ctx, [%{"fail" => true}])
    run = answer!(ctx, run, %{"answer" => "stop", "note" => "Not today."})
    assert run.state == :failed
    assert run.error =~ "Not today."
  end

  test "trying again past the loop ceiling fails the run with the group's sentence", ctx do
    Application.put_env(:mishka_automation, :loops, max: 1)
    run = run!(ctx, [%{"fail" => true}])
    run = answer!(ctx, run, %{"answer" => "again"})
    assert run.state == :waiting
    run = answer!(ctx, run, %{"answer" => "again"})
    assert run.state == :failed
    assert run.error =~ "Group Each failed"
  end

  test "nobody answering in time fails the run", ctx do
    run = run!(ctx, [%{"fail" => true}])

    ctx
    |> card(run)
    |> Ash.Changeset.for_update(:expire, %{},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.update!()

    drain()
    run = MishkaAutomation.get_run!(run.id, opts(ctx))
    assert run.state == :failed
    assert run.error =~ "in time"
  end
end
