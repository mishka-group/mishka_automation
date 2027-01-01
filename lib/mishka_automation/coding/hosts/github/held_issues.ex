# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.HeldIssues do
  @moduledoc """
  The step type `github.held_issues`: what a person's answer means for the issues that came over a day's
  limit and wait (`MishkaAutomation.Coding.Hosts.GitHub.NewIssue`, `MishkaAutomation.Arrivals`). It
  stands after the card of its run.

  | Outcome | When |
  |---|---|
  | `taken` | there are some: `issues` names them |
  | `none` | nothing waits any more |

  With `answer` set to `check` they are let go: a "Send a signal" step for each, with the item under
  `held`, starts the workflow for it again, with no limit. With `leave` they are closed for the count, and
  nothing is done about them. It asks GitHub nothing, and a try in the sandbox takes none.
  """

  use MishkaAutomation.StepType,
    key: "github.held_issues",
    label: "Take the issues that wait",
    summary: "Lets the issues held back by a day's limit go on, or leaves them alone.",
    kind: :tool,
    effect: :none,
    repeat: :harmless,
    outcomes: ["taken", "none"],
    settings: MishkaAutomation.Coding.Hosts.GitHub.HeldIssues.Settings

  alias MishkaAutomation.Arrivals
  alias MishkaAutomation.StepType

  defmodule Settings do
    @moduledoc "What the person said."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :answer, String.t(),
        default: "check",
        derives: "sanitize(trim) validate(enum=String[check::leave])",
        doc: "`check` lets them go on, `leave` leaves them alone."
    end
  end

  defmodule Output do
    @moduledoc "What a Take the issues that wait step hands on."
    use GuardedStruct

    guardedstruct do
      field :issues, list(),
        derives: "validate(optional=[list])",
        doc: "Each issue: its number, its repository and the workflow that held it."

      field :count, integer(), derives: "validate(optional=[integer])", doc: "How many they are."
    end
  end

  @impl StepType
  @doc "The issues."
  def output, do: Output

  @impl StepType
  def asked_by, do: "GitHub, issue, held back, limit, all the same"

  @impl StepType
  @doc "The words of its Setup's fields."
  def labels, do: %{answer: gettext("What happens to them")}

  @impl StepType
  @doc "The Setup's one key: what happens to them."
  def setup_keys(_context),
    do: [
      [
        name: :answer,
        type: :select,
        options: [
          {gettext("Check them all the same"), "check"},
          {gettext("Leave them alone"), "leave"}
        ],
        label: gettext("What happens to them"),
        required: true
      ]
    ]

  @impl StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(_params, %{sandbox: true}), do: taken([], nil)

  def run(%{settings: settings}, context) do
    workflow_id = get_in(context, [:origin, :workflow_id])
    at = %{site_id: context[:site_id], workflow_id: workflow_id, run_id: context[:run_id]}

    with {:ok, held} <- Arrivals.take(at, state(settings.answer)), do: taken(held, workflow_id)
  end

  defp state("leave"), do: :left
  defp state(_check), do: :let_go

  # One issue that was edited waits more than once, and is checked once: as it is now.
  defp taken(held, workflow_id) do
    issues =
      for row <- Enum.uniq_by(held, & &1.thing),
          do: %{
            "number" => String.to_integer(row.thing),
            "repository" => row.place,
            "workflow" => workflow_id
          }

    outcome = if issues == [], do: "none", else: "taken"
    {:ok, %{outcome: outcome, output: %{"issues" => issues, "count" => length(issues)}}}
  end
end
