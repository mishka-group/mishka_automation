# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JournalTrimTest do
  @moduledoc """
  The nightly trim takes a site's journal and log lines older than the site keeps them, and the
  runs stay.
  """
  # The settings cache and the app config are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Resources.Actions.TrimJournal
  alias MishkaAutomation.RunEvent
  alias MishkaAutomation.Settings.SiteLimits

  require Ash.Query

  setup :automation_site

  setup do
    %{other: create_site!()}
  end

  defp draft(groups \\ nil) do
    %{
      "meta" => %{"name" => "Ops"},
      "triggers" => [%{"type" => "manual"}],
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
    |> published_workflow!(opts(ctx))
  end

  test "the nightly trims run as jobs for every active site", _ctx do
    AshOban.schedule(RunEvent, :trim)
    AshOban.schedule(MishkaAutomation.Signal, :trim)

    assert %{failure: 0, discard: 0} =
             Oban.drain_queue(queue: :automation, with_safety: false, with_recursion: true)
  end

  test "the nightly trim takes a site's journal lines older than its days, and the runs stay",
       ctx do
    workflow = published!(ctx)
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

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

    ref = watch_telemetry([TrimJournal.trimmed_event()])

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

  test "trimming the journal is the night's job, never a person's", ctx do
    workflow = published!(ctx)
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

    line =
      Ash.create!(RunEvent, %{run_id: run.id, kind: "log", message: "A line."},
        action: :write,
        tenant: ctx.site.id,
        authorize?: false
      )

    assert {:error, %Ash.Error.Forbidden{}} =
             RunEvent
             |> Ash.ActionInput.for_action(:trim, %{}, opts(ctx))
             |> Ash.run_action()

    assert {:error, %Ash.Error.Forbidden{}} =
             line
             |> Ash.Changeset.for_destroy(:trimmed, %{}, opts(ctx))
             |> Ash.destroy()

    assert [_kept] =
             RunEvent
             |> Ash.Query.filter(run_id == ^run.id and kind == "log")
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end
end
