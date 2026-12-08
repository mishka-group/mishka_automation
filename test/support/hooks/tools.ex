# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.Tools do
  @moduledoc """
  A test extension's tools on the core's `agent:operations` event: a read, a create its destroy
  undoes, a publish, and nine updates, all of `MishkaAutomation.Project`.
  """
  use MishkaCmsCore.Agent.Operation

  alias MishkaAutomation.Project
  alias MishkaCmsCore.Agent.Operation

  @impl MishkaCmsCore.Agent.Operation
  def operations do
    [
      operation("automation_test:project:read", :read),
      operation("automation_test:project:create", :create),
      operation("automation_test:project:destroy", :destroy),
      operation("automation_test:project:publish", :publish)
      | for(n <- 1..9, do: operation("automation_test:project:update_#{n}", :update))
    ]
  end

  defp operation(name, action),
    do:
      Operation.new!(%{
        name: name,
        resource: Project,
        action: action,
        stages: [:dispatched, :action_committed],
        required: [:action_committed]
      })
end
