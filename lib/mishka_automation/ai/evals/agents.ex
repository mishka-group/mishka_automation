# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Agents do
  @moduledoc """
  The suite "Agents and tools" of a site (`automation.agents`, #335): the model in use picks the right tool,
  leaves the others alone, asks before a change and stops at its caps, read from the calls it made and not from
  their order (`MishkaAutomation.AI.Evals.Small`). Its examples are shipped
  (`MishkaAutomation.AI.Evals.Shipped.Agents`), and an extension ships those of its own tools.
  """

  use MishkaAutomation.Evals.Subject,
    key: "automation.agents",
    label: "Agents and tools",
    summary: "Gives an agent a goal and reads which tools it asked for.",
    part: :tools,
    tries_models: true,
    work: "tasks",
    tries: 3,
    seconds: 240,
    at_once: 2

  use MishkaAutomation.AI.Evals.Small
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  defdelegate jobs(suite), to: MishkaAutomation.AI.Evals.Small

  @impl true
  def suite,
    do: %{
      runs_on: :hand,
      name: gettext("Agents and tools"),
      proves: gettext("An agent picks the right tool and stays inside its policy.")
    }
end
