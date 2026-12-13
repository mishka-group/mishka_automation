# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.Tools do
  @moduledoc """
  A test extension's tools on the core's `agent:operations` event: a read, a create its destroy
  undoes and nine updates of `MishkaAutomation.Project`, and a publish of
  `MishkaAutomation.Workflow` (a project has none, and a tool whose action is missing cannot be
  called, so the Library would leave it out).
  """
  use MishkaCmsCore.Agent.Operation

  alias MishkaAutomation.{Project, Workflow}
  alias MishkaCmsCore.Agent.Operation

  @impl MishkaCmsCore.Agent.Operation
  def operations do
    [
      operation("automation_test:project:read", :read),
      operation("automation_test:project:create", :create),
      operation("automation_test:project:destroy", :destroy),
      operation("automation_test:project:publish", :publish, Workflow)
      | for(n <- 1..9, do: operation("automation_test:project:update_#{n}", :update))
    ]
  end

  defp operation(name, action, resource \\ Project),
    do:
      Operation.new!(%{
        name: name,
        resource: resource,
        action: action,
        stages: [:dispatched, :action_committed],
        required: [:action_committed]
      })
end

defmodule MishkaAutomation.Test.Hooks.UncallableTool do
  @moduledoc """
  A test extension's operation on the core's `agent:operations` event that names no resource, so
  nobody can call it: the hub and the Library leave it out of their tools and count it apart.
  """
  use MishkaCmsCore.Agent.Operation

  alias MishkaCmsCore.Agent.Operation

  @impl MishkaCmsCore.Agent.Operation
  def operations,
    do: [
      Operation.new!(%{
        name: "automation_test:nothing:run",
        stages: [:dispatched],
        required: [:dispatched]
      })
    ]
end
