# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.SchedulersTest do
  use MishkaAutomation.Test.Case, async: false

  import Ecto.Query, only: [where: 3]

  alias MishkaAutomation.{Run, Wait}

  @delay %{
    "id" => "wait",
    "group" => "main",
    "type" => "delay",
    "name" => "wait",
    "settings" => %{"seconds" => 3600}
  }

  setup do
    sites =
      for _ <- 1..2 do
        site = create_site!()
        admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)

        project =
          create_project!(%{name: "Content"}, actor: admin, tenant: site.id)

        draft = %{
          "meta" => %{"name" => "Waits"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "main", "name" => "Main"}],
          "steps" => [@delay]
        }

        workflow =
          %{project_id: project.id, draft: draft}
          |> published_workflow!(actor: admin, tenant: site.id)

        %{site: site, admin: admin, workflow: workflow}
      end

    %{sites: sites}
  end

  defp start!(%{site: site, admin: admin, workflow: workflow}),
    do: start_run!(%{workflow_id: workflow.id}, actor: admin, tenant: site.id)

  defp reload(%{site: site, admin: admin}, %Run{id: id}),
    do: MishkaAutomation.get_run!(id, actor: admin, tenant: site.id)

  defp reload(%{site: site, admin: admin}, %Wait{id: id}),
    do: Ash.get!(Wait, id, actor: admin, tenant: site.id)

  defp waits(%{site: site, admin: admin}, run) do
    waits = MishkaAutomation.list_waits!(actor: admin, tenant: site.id)
    Enum.filter(waits, &(&1.run_id == run.id))
  end

  defp card_run!(%{site: site, admin: admin, workflow: workflow}) do
    draft = %{
      "meta" => %{"name" => "Cards"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go?", "answered_by" => ["user:#{admin.id}"]}
        }
      ]
    }

    cards =
      %{project_id: workflow.project_id, draft: draft}
      |> published_workflow!(actor: admin, tenant: site.id)

    run = start_run!(%{workflow_id: cards.id}, actor: admin, tenant: site.id)
    drain()
    run
  end

  defp expire_jobs(%Wait{id: id}) do
    worker = inspect(MishkaAutomation.Engine.Workers.Expire)

    Oban.Job
    |> where(
      [job],
      job.worker == ^worker and fragment("?->'primary_key'->>'id' = ?", job.args, ^id)
    )
    |> MishkaAutomation.Repo.all()
  end

  defp move_until!(%Wait{id: id}, until) do
    MishkaAutomation.Repo.query!("UPDATE mishka_automation_waits SET until = $2 WHERE id = $1", [
      Ecto.UUID.dump!(id),
      until
    ])
  end

  defp due_wait!(%{site: site}, run) do
    Wait
    |> Ash.Changeset.for_create(
      :open,
      %{
        run_id: run.id,
        step_id: "wait",
        visit: 1,
        kind: :timer,
        until: DateTime.add(DateTime.utc_now(), -60, :second)
      },
      tenant: site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.create!()
  end

  test "the :expire scheduler ends the due wait of every site and leaves the rest open", ctx do
    waiting =
      for site <- ctx.sites do
        run = start!(site)
        drain()
        assert reload(site, run).state == :waiting
        [later] = waits(site, run)
        {site, run, later, due_wait!(site, run)}
      end

    AshOban.Test.schedule_and_run_triggers({Wait, :expire}, with_recursion: true)
    drain()

    for {site, run, later, due} <- waiting do
      assert reload(site, due).state == :expired
      assert reload(site, later).state == :open
      assert reload(site, run).state == :succeeded
    end
  end

  test "a card whose end moved before its queued job's time is ended by the next sweep",
       %{sites: [site | _]} do
    run = card_run!(site)
    [card] = waits(site, run)
    assert card.kind == :decision and card.state == :open
    assert [%Oban.Job{state: "scheduled"}] = expire_jobs(card)

    move_until!(card, DateTime.add(DateTime.utc_now(), -60, :second))
    AshOban.Test.schedule_and_run_triggers({Wait, :expire}, with_recursion: true)

    assert reload(site, card).state == :expired
  end

  test "the :advance scheduler queues every site's orphaned run again and leaves the rest", ctx do
    runs =
      for site <- ctx.sites do
        orphan = start!(site)
        done = start!(site)
        MishkaAutomation.cancel_run!(done, actor: site.admin, tenant: site.site.id)
        {site, orphan, done}
      end

    {_count, _} = Oban.cancel_all_jobs(Oban.Job)

    # the scheduler runs on automation and its jobs on automation_runs; AshOban's test helper
    # drains only the trigger's own queue, so `drain/1` runs both
    AshOban.schedule(Run, :advance)
    drain()

    for {site, orphan, done} <- runs do
      assert reload(site, orphan).state == :waiting
      assert reload(site, done).state == :cancelled
    end
  end

  test "nobody but the engine reads through the triggers' read", %{sites: sites} do
    for site <- sites, do: site |> start!() |> then(&due_wait!(site, &1))

    for %{admin: admin} <- sites, resource <- [Run, Wait] do
      assert {:ok, []} =
               resource
               |> Ash.Query.for_read(:engine_read, %{}, actor: admin)
               |> Ash.read()
    end
  end
end
