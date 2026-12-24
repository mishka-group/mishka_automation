# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.EvalSubjects do
  @moduledoc """
  Adds the suite of a workflow's AI steps (`MishkaAutomation.AI.Evals.Workflow`, #329), "Safety" and
  "Agents and tools" (#335) on `"automation:eval:subjects"`, as an extension adds its own. Stopping it in
  the installer leaves the workflows and those two parts without a suite.
  """
  use MishkaInstaller.Event.Hook, event: "automation:eval:subjects", initial: %{priority: 20}

  alias MishkaAutomation.AI.Evals.{Agents, Safety, Workflow}
  alias MishkaAutomation.Plugins

  @impl true
  def call(data), do: Plugins.append(data, :modules, [Workflow, Safety, Agents])
end
