# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.BeforeStartTest do
  @moduledoc """
  The checks before a run starts (`MishkaAutomation.Engine.BeforeStart`): a site with Automation
  switched off starts nothing, a trigger skips a workflow already running, and a plugin refuses
  with its own sentence.
  """

  # The settings cache and the compiled event are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.BeforeStart
  alias MishkaCmsCore.Settings

  defmodule OverBudget do
    @moduledoc false
    def call(%{sandbox: false} = data),
      do: {:reply, :halt, %{data | refuse: "Stopped: over this month's budget."}}

    def call(data), do: {:reply, data}
  end

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    draft = %{
      "meta" => %{"name" => "Checks"},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => "g",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 60}
        }
      ]
    }

    workflow =
      %{project_id: project.id, draft: draft}
      |> published_workflow!(actor: admin, tenant: site.id)

    %{workflow: workflow}
  end

  defp start(ctx, attrs \\ %{}),
    do:
      MishkaAutomation.start_run(Map.put(attrs, :workflow_id, ctx.workflow.id),
        actor: ctx.admin,
        tenant: ctx.site.id
      )

  defp message({:error, %Ash.Error.Invalid{errors: errors}}),
    do: Enum.map_join(errors, " ", &Exception.message/1)

  test "a start on a site with Automation switched off is refused with the sentence", ctx do
    ref =
      watch_telemetry([[:mishka_cms, :automation_run, :refused]])

    Settings.put(MishkaAutomation.Settings.Switch.keys().on, false, site_id: ctx.site.id)

    assert message(start(ctx)) =~ "Automation is switched off on this site"

    assert {:error, "Automation is switched off on this site."} =
             BeforeStart.check(ctx.workflow, %{
               started_by_kind: :schedule,
               sandbox: false,
               actor: nil,
               input: %{}
             })

    assert_received {[:mishka_cms, :automation_run, :refused], ^ref, _, %{check: :site_switch}}
    assert MishkaAutomation.list_runs!(actor: ctx.admin, tenant: ctx.site.id) == []

    Settings.put(MishkaAutomation.Settings.Switch.keys().on, true, site_id: ctx.site.id)
    assert {:ok, _run} = start(ctx)
  end

  test "a trigger skips a workflow already running; a person may start one more", ctx do
    assert {:ok, _run} = start(ctx)
    assert {:ok, _second} = start(ctx)

    assert {:error, "Skipped: this workflow is already running."} =
             BeforeStart.check(ctx.workflow, %{
               started_by_kind: :schedule,
               sandbox: false,
               actor: nil,
               input: %{}
             })
  end

  test "a plugin refuses with its own sentence", ctx do
    :ok = plug_in(BeforeStart.event(), OverBudget)

    assert message(start(ctx)) =~ "over this month's budget"
    assert {:ok, _sandbox} = start(ctx, %{sandbox: true})
  end
end
