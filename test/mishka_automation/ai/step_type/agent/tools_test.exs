# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Agent.ToolsTest do
  @moduledoc """
  The tools an agent step offers: the examples of a hub tool's name as a provider takes it, and that
  a tool keeps its name when another one of the step leaves (#300).
  """
  # The hub's test tools are plugins on a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.StepType.Agent.{Settings, Tools}
  alias MishkaAutomation.Test.Hooks.HubOperations
  alias MishkaCmsCore.Agent.Operation

  doctest Tools

  setup :automation_site

  defp plan(ctx, tools) do
    {:ok, settings} = Settings.builder(%{"prompt" => "x", "tools" => tools})

    Tools.plan(
      settings,
      %{
        site_id: ctx.site.id,
        run_id: Ash.UUID.generate(),
        step_id: "agent",
        actor: ctx.admin,
        origin: %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}
      },
      [],
      nil
    )
  end

  test "a tool keeps the name it goes by when another of the step is no longer offered", ctx do
    :ok = plug_in(Operation.event(), HubOperations)

    :ok =
      MishkaCmsCore.Install.Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    # Both write as `hub_test-project-read` for a provider; the first is no tool of this site.
    assert {:ok, plan} = plan(ctx, ["hub_test.project.read", "hub_test:project:read"])
    assert %{"hub_test-project-read-2" => %{name: "hub_test:project:read"}} = plan.tools
    assert plan.missing == %{"hub_test-project-read" => "hub_test.project.read"}
    assert Tools.hidden(plan) == ["hub_test-project-read"]
  end

  test "a run without its origin has no caller, so its agent is no agent from outside", ctx do
    {:ok, settings} = Settings.builder(%{"prompt" => "x", "tools" => []})
    context = %{site_id: ctx.site.id, run_id: Ash.UUID.generate(), actor: ctx.admin}
    assert {:error, _sentence} = Tools.plan(settings, context, [], nil)
  end
end
