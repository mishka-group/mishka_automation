# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Step do
  @moduledoc """
  One step of a workflow: its id, its step type, its name and the rules the engine runs it by.
  Its settings are built by `MishkaAutomation.Workflow.Definition` with the step type's own
  settings module, since only the registry knows which one (`MishkaAutomation.Plugins`).

  `group` names the Builder's group the step sits in (`MishkaAutomation.Workflow.Draft`). A step
  `MishkaAutomation.Workflow.Draft.compile/1` makes for a pipe's condition names that pipe
  instead (`pipe`, its place from 1), so a problem found on it is shown on the pipe.

  A step may be stricter than its step type, never looser: `effect`, `publishes` and
  `risk_class` add to what its type says (`MishkaAutomation.Trust.Gate.facts/2`), so a step the
  author knows reaches further waits for a person where its type alone would not. The builder carries
  them as they are (`MishkaAutomation.Workflow.OwnWords`).
  """

  use GuardedStruct

  alias MishkaAutomation.Workflow.Definition

  defmodule Retry do
    @moduledoc "How often a failed step is tried again, and how long it waits between tries."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :max_attempts, integer(),
        default: 3,
        derives: "validate(integer, min_len=1, max_len=10)"

      field :backoff_seconds, integer(),
        default: 10,
        derives: "validate(integer, min_len=1, max_len=3600)",
        doc: "The wait before the second attempt; it doubles for each one after."
    end
  end

  defmodule Sandbox do
    @moduledoc """
    What a sandbox run does with the step, as its author picked it in the Builder's Sandbox chip:
    `"record"` writes it down (the default for a step with an effect), `"answer"` answers with
    `outcome` and `output` in its place, `"run"` runs it for real (only when its step type has
    `sandbox_runs`). A run's own stand-ins win over it (`MishkaAutomation.Run`'s `stand_ins`).
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :mode, String.t(),
        default: "record",
        derives: "sanitize(trim, downcase) validate(enum=String[record::answer::run])"

      field :outcome, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=80])",
        doc: ~s(For "answer": one of its step type's outcomes, or "error".)

      field :output, map(),
        default: %{},
        derives: "validate(map)",
        doc: ~s(For "answer": what the step hands on.)
    end
  end

  defmodule Check do
    @moduledoc """
    A check of the step (#336): a grader (`MishkaAutomation.Evals.Grader`) that runs on a step, with
    its options, read after each time the step made its output and before any next step reads it
    (`MishkaAutomation.Engine.StepChecks`). `when_fails` says what a failure does: `"hold"` keeps
    the step from going on, `"ask"` asks a person, `"note"` only writes it down.
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :check, String.t(),
        enforce: true,
        derives: "sanitize(trim, downcase) validate(string, not_empty, max_len=120)",
        doc: "The key of a registered check, such as `rule.length`."

      field :options, map(),
        default: %{},
        derives: "validate(map)",
        doc: "What the check is given; its own options module builds them."

      field :when_fails, String.t(),
        default: "hold",
        derives: "sanitize(trim, downcase) validate(enum=String[hold::ask::note])"

      field :timeout_seconds, integer(),
        default: 30,
        derives: "validate(integer, min_len=1, max_len=120)",
        doc: "How long it may take; a check with no answer by then is \"unknown\"."
    end
  end

  defmodule Position do
    @moduledoc "Where the Builder draws a step on its canvas."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :x, integer(),
        default: 0,
        derives: "sanitize(clamp=[-100000, 100000]) validate(integer)"

      field :y, integer(),
        default: 0,
        derives: "sanitize(clamp=[-100000, 100000]) validate(integer)"
    end
  end

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :id, String.t(),
      enforce: true,
      derives: "sanitize(trim, downcase) validate(string, max_len=40, regex=^[a-z][a-z0-9_]*$)",
      doc: "Unique in the workflow; edges and later steps' paths (`steps.<id>.output`) name it."

    field :type, String.t(),
      enforce: true,
      derives: "sanitize(trim, downcase) validate(string, max_len=120)",
      doc: "The key of a registered step type."

    field :name, String.t(),
      enforce: true,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=120)"

    field :note, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=1000])"

    dynamic_field :settings, doc: "As given; the Definition builds them with the step type."

    field :timeout_seconds, integer(),
      default: 300,
      derives: "validate(integer, min_len=1, max_len=86400)",
      doc: "How long one attempt may run. A wait for a person or a timer is not counted."

    field :retry, map(),
      default: %{},
      doc: "Built with `MishkaAutomation.Workflow.Step.Retry`."

    field :position, map(),
      default: %{},
      doc: "Where the Builder draws it; built with `MishkaAutomation.Workflow.Step.Position`."

    field :sandbox, map(),
      doc: "What a sandbox run does with it; built with `MishkaAutomation.Workflow.Step.Sandbox`."

    field :fallback, String.t(),
      derives: "sanitize(trim, downcase) validate(optional=[string, max_len=80])",
      doc:
        "\"If it still fails\": the key of a fallback (`MishkaAutomation.Fallback`) its failure takes once its tries are used up; empty, its group decides. Read in a group that runs in order (`MishkaAutomation.Workflow.Draft`)."

    field :review, String.t(),
      derives:
        "sanitize(trim, downcase) validate(optional=[enum=String[level::before::result::error]])",
      doc:
        "\"When a person looks at this step\": `level` (or empty), as the level says; `before`, a card before it runs at every level; `result`, a card on its result before the run goes on; `error`, a card only when it failed after its tries (`MishkaAutomation.Engine.Walk`). A step that asks a person itself never takes one."

    field :ends_on, list(),
      derives: "validate(optional=[list, max_len=50])",
      doc:
        "The outcomes of its own a run may end on here on purpose, with no pipe for them (`MishkaAutomation.StepType.unfollowed/4`): it ends well and nobody is warned. One that did not go well marks the run all the same."

    field :checks, list(),
      default: [],
      doc:
        "What its output has to pass before the run goes on, at most 20; each built with `MishkaAutomation.Workflow.Step.Check`."

    field :group, String.t(),
      derives:
        "sanitize(trim, downcase) validate(optional=[string, max_len=24, regex=^[a-z][a-z0-9_]*$])",
      doc: "The key of the Builder's group it sits in."

    field :keep_rounds, boolean(),
      derives: "validate(optional=[boolean])",
      doc:
        "Set by a loop that keeps its rounds (`MishkaAutomation.Workflow.Draft`): the engine keeps every round of it under `steps.<id>.rounds`."

    field :pipe, integer(),
      derives: "validate(optional=[integer, min_len=1, max_len=2000])",
      doc: "The place, from 1, of the pipe whose condition this step checks."

    field :effect, String.t(),
      derives:
        "sanitize(trim, downcase) validate(optional=[enum=String[undoable::outside::permanent]])",
      doc: "An effect stricter than its step type's; a looser one is ignored."

    field :publishes, boolean(),
      derives: "validate(optional=[boolean])",
      doc: "True when it makes something public, though its step type does not say so."

    field :risk_class, String.t(),
      derives:
        "sanitize(trim, downcase) validate(optional=[string, max_len=80, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$])",
      doc: "A risk class its step type does not name (`MishkaAutomation.RiskClass`)."

    field :level, integer(),
      derives: "validate(optional=[integer, min_len=1, max_len=4])",
      doc:
        "The lowest level of the groups it sits in (`MishkaAutomation.Workflow.Draft`); the level gate takes it when it is lower than the run's."

    field :group_budgets, list(),
      derives: "validate(optional=[list, max_len=20])",
      doc:
        "The budgets of the groups it sits in, the nearest first, each `%{\"group\", \"name\", \"cap\"}` (`MishkaAutomation.Workflow.Draft`); what its calls cost counts against each (`MishkaAutomation.Spend.GroupCap`)."
  end

  @doc false
  def check(attrs) do
    with {:ok, retry} <- Definition.part(attrs, :retry, Retry),
         {:ok, position} <- Definition.part(attrs, :position, Position),
         {:ok, sandbox} <- sandbox(attrs),
         {:ok, checks} <- Definition.checks(attrs) do
      {:ok,
       Map.merge(attrs, %{retry: retry, position: position, sandbox: sandbox, checks: checks})}
    end
  end

  defp sandbox(%{sandbox: given} = attrs) when not is_nil(given),
    do: Definition.part(attrs, :sandbox, Sandbox)

  defp sandbox(_none), do: {:ok, nil}
end
