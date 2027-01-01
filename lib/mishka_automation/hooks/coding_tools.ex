# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.CodingTools do
  @moduledoc """
  The tools of the MCP hub a coding agent works with (#40, #71), on `"hub:tools"`, in the group
  `dev`:

    * `machines.pair`: ties the machine the agent runs on to it, with the code of the page Coding
      agents (`MishkaAutomation.CodingMachine :pair_agent`). It gives the agent nothing it could not
      do before, so it runs alone.
    * `tasks.list`, `tasks.claim`, `tasks.context`, `tasks.progress`, `tasks.ask`, `tasks.release` and
      `tasks.submit`: the coding tasks its machine may take and the ones it has
      (`MishkaAutomation.Coding.Tasks.Agent`). They write only to the task itself, and a person can
      free or stop it, so they run alone. What an agent may not do alone it asks with `tasks.ask`.
  """

  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 12}

  alias MishkaAutomation.Coding.Tasks.Agent
  alias MishkaAutomation.CodingMachine

  @tasks [
    {"tasks.list", :read_ready,
     "Lists the coding tasks this machine may take, and the ones it has. A task a person names is found here, by its title. Never look for it in the workflows: you need nothing of them."},
    {"tasks.claim", :claim_task,
     "Takes one coding task of tasks.list, the next one when none is named. Only one agent can hold a task: a second claim is refused."},
    {"tasks.context", :read_context,
     "Gives what you need for a task you claimed: what is wrong, the repository, the branch and how to work."},
    {"tasks.skill", :read_skill,
     "Reads a file of a skill your task has: the skills of tasks.context are the rules of the site you follow."},
    {"tasks.progress", :add_progress,
     "Writes one line to the log of your task, so people can follow it."},
    {"tasks.ask", :ask_person,
     "Asks a person, before you do something you may not do alone or for what only a person knows, and waits for the answer."},
    {"tasks.release", :release_task,
     "Gives a task you cannot do back, with the reason, for another agent or a person."},
    {"tasks.submit", :submit_work,
     "Hands your work in. The site runs its checks: you cannot pass your own work."}
  ]

  @impl true
  def call(data), do: {:reply, Map.update(data, :tools, tools(), &(&1 ++ tools()))}

  @doc "The tools this plugin adds."
  @spec tools() :: [map()]
  def tools do
    [
      %{
        name: "machines.pair",
        resource: CodingMachine,
        action: :pair_agent,
        group: "dev",
        default: :alone,
        needs: CodingMachine.readers(),
        summary:
          "Pairs this machine with the code a person gives you, as in \"Pair this machine with the code 7K2-94Q\". Do it once, before any tasks tool."
      }
      | for {name, action, summary} <- @tasks do
          %{
            name: name,
            resource: Agent,
            action: action,
            group: "dev",
            default: :alone,
            needs: CodingMachine.readers(),
            summary: summary
          }
        end
    ]
  end
end
