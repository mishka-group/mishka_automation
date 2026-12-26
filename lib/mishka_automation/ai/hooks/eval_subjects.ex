# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.EvalSubjects do
  @moduledoc """
  Adds the suite of a workflow's AI steps (`MishkaAutomation.AI.Evals.Workflow`, #329), "Safety", "Agents and tools",
  "Workflow steps", "MCP hub" and "Builder assistant" (#335) and "Checks and judges", which proves the judge
  (`MishkaAutomation.AI.Evals.Marks`, #333), and "A tool or a skill", "A prompt" and "A bot", which a person makes suites
  of in New suite (`MishkaAutomation.AI.Evals.Tool`, `MishkaAutomation.AI.Evals.Prompt`, #43,
  `MishkaAutomation.AI.Evals.Bot`), on `"automation:eval:subjects"`, as an extension adds its own.
  Stopping it in the installer leaves the workflows and those parts without a suite.
  """
  use MishkaInstaller.Event.Hook, event: "automation:eval:subjects", initial: %{priority: 20}

  alias MishkaAutomation.AI.Evals.{
    Agents,
    Bot,
    Builder,
    Hub,
    Marks,
    Prompt,
    Safety,
    Steps,
    Tool,
    Workflow
  }

  alias MishkaAutomation.Plugins

  @impl true
  def call(data),
    do:
      Plugins.append(data, :modules, [
        Workflow,
        Safety,
        Agents,
        Steps,
        Hub,
        Builder,
        Marks,
        Tool,
        Prompt,
        Bot
      ])
end
