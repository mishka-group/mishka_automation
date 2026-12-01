# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.SchedulersTest do
  use MishkaAutomation.DataCase, async: false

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
          MishkaAutomation.create_project!(%{name: "Content"}, actor: admin, tenant: site.id)

        draft = %{
          "meta" => %{"name" => "Waits"},
          "trigger" => %{"type" => "manual"},
          "groups" => [%{"key" => "main", "name" => "Main"}],
          "steps" => [@delay]
        }

        workflow =
          %{project_id: project.id, draft: draft}
          |> MishkaAutomation.create_workflow!(actor: admin, tenant: site.id)
          |> MishkaAutomation.publish_workflow!(actor: admin, tenant: site.id)

        %{site: site, admin: admin, workflow: workflow}
      end

    %{sites: sites}
  end

  defp start!(%{site: site, admin: admin, workflow: workflow}),
    do: MishkaAutomation.start_run!(%{workflow_id: workflow.id}, actor: admin, tenant: site.id)

  defp reload(%{site: site, admin: admin}, %Run{id: id}),
    do: MishkaAutomation.get_run!(id, actor: admin, tenant: site.id)

  defp reload(%{site: site, admin: admin}, %Wait{id: id}),
    do: Ash.get!(Wait, id, actor: admin, tenant: site.id)

  defp waits(%{site: site, admin: admin}, run) do
    waits = MishkaAutomation.list_waits!(actor: admin, tenant: site.id)
    Enum.filter(waits, &(&1.run_id == run.id))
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

  defp drain, do: Oban.drain_queue(queue: :automation, with_recursion: true)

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

    for {site, run, later, due} <- waiting do
      assert reload(site, due).state == :expired
      assert reload(site, later).state == :open
      assert reload(site, run).state == :succeeded
    end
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

    AshOban.Test.schedule_and_run_triggers({Run, :advance}, with_recursion: true)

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
