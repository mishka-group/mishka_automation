# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JournalTrimTest do
  @moduledoc """
  The nightly trim takes a site's journal and log lines older than the site keeps them, and the
  runs stay.
  """
  # The settings cache and the app config are every test's.
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Resources.Actions.TrimJournal
  alias MishkaAutomation.RunEvent
  alias MishkaAutomation.Settings.SiteLimits

  require Ash.Query

  setup do
    site = create_site!()
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)
    %{site: site, other: other, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp draft(groups \\ nil) do
    %{
      "meta" => %{"name" => "Ops"},
      "trigger" => %{"type" => "manual"},
      "groups" => groups || [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => (groups && hd(groups)["key"]) || "main",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 1}
        }
      ]
    }
  end

  defp published!(ctx, draft \\ draft()) do
    %{project_id: ctx.project.id, draft: draft}
    |> MishkaAutomation.create_workflow!(opts(ctx))
    |> MishkaAutomation.publish_workflow!(opts(ctx))
  end

  test "the nightly trim takes a site's journal lines older than its days, and the runs stay",
       ctx do
    workflow = published!(ctx)
    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))

    line = fn ->
      Ash.create!(RunEvent, %{run_id: run.id, kind: "log", message: "A line."},
        action: :write,
        tenant: ctx.site.id,
        authorize?: false
      )
    end

    old = line.()
    kept = line.()

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_run_events SET at = now() - interval '40 days' WHERE seq = $1",
      [old.seq]
    )

    rows = SiteLimits.rows(ctx.site.id)
    {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"journal_days" => 30})

    ref = :telemetry_test.attach_event_handlers(self(), [TrimJournal.trimmed_event()])

    assert {:ok, 1} =
             RunEvent
             |> Ash.ActionInput.for_action(:trim, %{}, tenant: ctx.site.id, authorize?: false)
             |> Ash.run_action()

    assert_receive {_event, ^ref, %{count: 1}, %{days: 30}}

    left =
      RunEvent
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(& &1.seq)

    assert kept.seq in left
    refute old.seq in left
    assert MishkaAutomation.get_run!(run.id, opts(ctx))
  end
end
