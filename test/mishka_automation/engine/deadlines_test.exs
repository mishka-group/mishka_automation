# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.DeadlinesTest do
  # `register!/2` rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Repo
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
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Time"}, actor: admin, tenant: site.id)
    publisher = create_user_with_permissions!([@workflow], site_id: site.id)

    MishkaAutomation.add_member!(
      %{project_id: project.id, user_id: publisher.id, role: :publisher},
      actor: admin,
      tenant: site.id
    )

    %{site: site, admin: admin, project: project, publisher: publisher}
  end

  defp opts(ctx, actor \\ nil), do: [actor: actor || ctx.admin, tenant: ctx.site.id]

  defp approval(id, group),
    do: %{
      "id" => id,
      "group" => group,
      "type" => "approval",
      "name" => id,
      "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
    }

  defp work(id, group), do: %{"id" => id, "type" => "test.work", "name" => id, "group" => group}

  defp start!(ctx, groups, steps, limits, input \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Time"},
      "trigger" => %{"type" => "manual"},
      "limits" => limits,
      "groups" => groups,
      "steps" => steps,
      "pipes" => pipes(groups)
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    MishkaAutomation.start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
  end

  defp pipes(groups) do
    groups
    |> Enum.map(& &1["key"])
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [from, to] -> %{"from" => from, "to" => to} end)
  end

  # the clock is not moved: the time limit is set in the past, as if it had passed
  defp pass!(table, ids) do
    Repo.query!(
      "UPDATE #{table} SET deadline_at = now() - interval '1 minute' WHERE id = ANY($1)",
      [Enum.map(ids, &Ecto.UUID.dump!/1)]
    )
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp waits(ctx, run),
    do: ctx |> opts() |> MishkaAutomation.list_waits!() |> Enum.filter(&(&1.run_id == run.id))

  test "a run has its limit's deadline, and 0 is no limit", ctx do
    main = [%{"key" => "main", "name" => "Main"}]
    run = start!(ctx, main, [work("one", "main")], %{"max_run_seconds" => 600})
    assert DateTime.diff(run.deadline_at, DateTime.utc_now(), :second) in 590..600

    run = start!(ctx, main, [work("one", "main")], %{"max_run_seconds" => 0})
    assert run.deadline_at == nil
    drain()
    assert reload(ctx, run).state == :succeeded
  end

  test "a person's card ends with the run's time when waiting counts, and the run fails when it passes",
       ctx do
    MishkaCmsCore.Settings.put(
      MishkaAutomation.Settings.Defaults.setting_keys().count_waiting,
      true,
      site_id: ctx.site.id
    )

    main = [%{"key" => "main", "name" => "Main"}]
    run = start!(ctx, main, [approval("ask", "main")], %{"max_run_seconds" => 600})
    drain()

    [card] = waits(ctx, run)
    assert DateTime.compare(card.until, reload(ctx, run).deadline_at) in [:lt, :eq]

    pass!("mishka_automation_runs", [run.id])

    card
    |> MishkaAutomation.answer_wait!(%{"answer" => "approved"}, opts(ctx, ctx.publisher))

    drain()
    run = reload(ctx, run)
    assert run.state == :failed
    assert run.error =~ "time limit"
  end

  for {rule, closed_as, run_state} <- [
        {"continue", :succeeded, :succeeded},
        {"fail", :failed, :failed}
      ] do
    test "a group past its time limit under #{rule} closes as #{closed_as}, and is not retried",
         ctx do
      ref =
        :telemetry_test.attach_event_handlers(self(), [
          [:mishka_cms, :automation_group, :timed_out]
        ])

      each = %{
        "key" => "each",
        "name" => "Each",
        "mode" => "for_each",
        "rules" => %{
          "items" => "input.items",
          "on_failure" => unquote(rule),
          "time_limit_seconds" => 3600,
          "retry" => %{"times" => 1, "then" => "fail"}
        }
      }

      groups = [each, %{"key" => "after", "name" => "After"}]
      steps = [approval("ask", "each"), work("last", "after")]
      run = start!(ctx, groups, steps, %{"max_run_seconds" => 0}, %{"items" => [1, 2]})
      drain()

      [first, _second] = waits(ctx, run)

      gate =
        ctx
        |> opts()
        |> MishkaAutomation.list_step_runs!()
        |> Enum.find(&(&1.run_id == run.id and &1.join_step_id))

      assert gate.deadline_at

      branches =
        ctx |> opts() |> MishkaAutomation.list_branches!() |> Enum.filter(&(&1.run_id == run.id))

      pass!("mishka_automation_branches", Enum.map(branches, & &1.id))

      MishkaAutomation.answer_wait!(first, %{"answer" => "approved"}, opts(ctx, ctx.publisher))
      drain()

      run = reload(ctx, run)
      assert run.state == unquote(run_state)

      assert_received {[:mishka_cms, :automation_group, :timed_out], ^ref, _,
                       %{closed_as: unquote(closed_as)}}

      # the timed-out group went straight on: its round ran once
      assert run.data["visits"]["each__each"] == 1
    end
  end
end
