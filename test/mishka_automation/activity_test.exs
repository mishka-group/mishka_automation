# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ActivityTest do
  @moduledoc """
  Runs in the core's activity log (`MishkaAutomation.Activity`, a branch of
  `MishkaCmsCore.Activity.Query`): a run's start and its end are entries of its site, filed under
  `MishkaAutomation.Run`, each naming its workflow and linking to the run; a failed run is an error;
  another site never reads them; and an open log hears a new one.
  """
  # The test step type is plugged into the node's `automation:steps` event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Activity.Query

  @resource to_string(MishkaAutomation.Run)

  setup :automation_site

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    MishkaAutomation.Test.Work.reset()
  end

  defp failed_run!(ctx) do
    draft = %{
      "meta" => %{"name" => "Nightly digest"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "a", "name" => "a"}],
      "steps" => [
        %{
          "id" => "a",
          "group" => "a",
          "type" => "test.work",
          "name" => "Work a",
          "retry" => %{"max_attempts" => 1}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))

    run =
      start_run!(%{workflow_id: workflow.id, input: %{"fail_steps" => ["a"]}}, opts(ctx))

    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  # The core files the email a failed run sends under the run too (its `mail` source); these are
  # Automation's own entries.
  defp page(site_id, extra \\ %{}) do
    %{site_id: site_id, limit: 20, resource: @resource}
    |> Map.merge(extra)
    |> Query.page()
    |> Enum.filter(&String.starts_with?(&1.id, "automation-"))
  end

  test "a run's start and its failure are entries of its site, linking to the run", ctx do
    run = failed_run!(ctx)
    assert run.state == :failed

    assert [failed, started] = page(ctx.site.id)
    assert {failed.action, failed.severity} == {:run_failed, :error}
    assert {started.action, started.severity} == {:run_started, :info}

    for entry <- [failed, started] do
      assert entry.link == MishkaAutomationWeb.Routes.run_path(run.id)
      assert entry.site_id == ctx.site.id
      assert entry.source_id == run.id
      assert unmarked(entry.message) =~ "Nightly digest"
      assert unmarked(entry.message) =~ "##{run.number}"
    end

    assert [%{action: :run_failed}] = page(ctx.site.id, %{severity: "error"})
    assert [%{action: :run_started}] = page(ctx.site.id, %{severity: "info"})
    assert page(ctx.site.id, %{severity: "warn"}) == []
  end

  test "another site reads none of them, a master reads them", ctx do
    run = failed_run!(ctx)

    assert page(create_site!().id) == []
    assert ctx.site.id in Enum.map(page(nil), & &1.site_id)
    assert run.id in Enum.map(page(nil), & &1.source_id)
  end

  test "an open log of the site hears a run's new entry", ctx do
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, UnionSource.topic(ctx.site.id))
    failed_run!(ctx)

    site_id = ctx.site.id
    assert_received {:activity_changed, ^site_id}
  end
end
