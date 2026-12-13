# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Fallback.Ask do
  @moduledoc """
  The core fallback `ask`: a card for a person (`MishkaAutomation.StepType.Recover`): **Try
  again**, **Carry on**, or **Stop the run**. By default the publishers of the workflow's project
  answer it, and it expires after 72 hours, which fails the run (owner, 2026-12-01). "Try again"
  is a loop back to the group's entry capped at the app's loop ceiling, so a person cannot loop
  for ever either; past it the run fails.
  """
  use MishkaAutomation.Fallback,
    key: "ask",
    label: "Ask a person",
    summary: "A person chooses: try again, carry on, or stop the run."

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Workflow.Parts

  @answered_by ["role:publisher"]
  @timeout_hours 72

  @impl true
  def compile(group, context) do
    stop = Parts.stop(group, context)
    carry = MishkaAutomation.Fallback.CarryOn.compile(group, context)

    ask =
      group
      |> Parts.made_step(
        "ask",
        "recover",
        plain("default", gettext_noop("{$group}: ask a person"), group: group.name)
      )
      |> Map.merge(%{
        settings: %{
          "prompt" =>
            plain(
              "default",
              gettext_noop("Group {$group} failed. Try it again, carry on, or stop the run?"),
              group: group.name
            ),
          "answered_by" => @answered_by,
          "timeout_hours" => @timeout_hours
        },
        retry: %{"max_attempts" => 1}
      })

    edges = [
      Parts.edge(ask.id, context.again, "again",
        group: group.key,
        max_visits: Defaults.loop_ceiling(),
        exhausted_to: stop.entry
      ),
      Parts.edge(ask.id, carry.entry, "carry_on", group: group.key)
    ]

    %{
      steps: [ask | stop.steps ++ carry.steps],
      edges: edges ++ stop.edges ++ carry.edges,
      entry: ask.id
    }
  end
end
