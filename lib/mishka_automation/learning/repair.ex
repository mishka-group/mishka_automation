# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Repair do
  @moduledoc """
  A repaired check (#423): one check that failed in one round of some work and passed in a later one, with what the lesson
  writer reads of it (`MishkaAutomation.Learning.Writer`). Whoever finds repairs makes one of these for each, as
  `MishkaAutomation.Coding.Tasks.Repairs` does for a coding task.

  `found`, `places`, `before`, `after` and `asked` are data to the writer, whoever wrote them: none is ever an
  instruction, and none is kept.
  """
  use GuardedStruct

  guardedstruct do
    field :kind, atom(),
      enforce: true,
      derives: "validate(enum=Atom[check::coding])",
      doc: "What it is as evidence, of `MishkaAutomation.LessonEvidence`."

    field :site_id, String.t(), enforce: true, derives: "validate(string, uuid)"
    field :project_id, String.t(), enforce: true, derives: "validate(string, uuid)"
    field :workflow_id, String.t(), derives: "validate(optional=[string, uuid])"
    field :run_id, String.t(), derives: "validate(optional=[string, uuid])"
    field :task_id, String.t(), derives: "validate(optional=[string, uuid])"
    field :step_id, String.t(), derives: "validate(optional=[string, max_len=120])"

    field :repository_key, String.t(),
      derives: "validate(optional=[string, max_len=500])",
      doc: "The repository it was on, with its code host."

    field :check, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=120)",
      doc: "The check's key."

    field :name, String.t(), enforce: true, derives: "validate(string)", doc: "The check's name."
    field :failed_round, integer(), derives: "validate(integer)"
    field :passed_round, integer(), derives: "validate(integer)"
    field :about, String.t(), default: "", derives: "validate(string)", doc: "What the work was."

    field :found, String.t(),
      default: "",
      derives: "validate(string)",
      doc: "What the check found, a sentence."

    field :places, list(String.t()), default: [], derives: "validate(list)"
    field :before, String.t(), default: "", derives: "validate(string)"
    field :after, String.t(), default: "", derives: "validate(string)"

    field :asked, String.t(),
      default: "",
      derives: "validate(string)",
      doc: "What a person said when they sent it back."

    field :outside, boolean(),
      default: true,
      derives: "validate(boolean)",
      doc:
        "Whether the work had read words somebody outside the site wrote; true when nobody said."
  end

  @doc "The check's name as it is kept."
  @spec cut(String.t()) :: String.t()
  def cut(name), do: String.slice(name, 0, 160)

  @doc "The repair as what a lesson rests on (`MishkaAutomation.LessonEvidence`)."
  @spec evidence(t()) :: map()
  def evidence(%__MODULE__{} = repair) do
    repair
    |> Map.take([
      :kind,
      :run_id,
      :task_id,
      :step_id,
      :check,
      :failed_round,
      :passed_round,
      :outside
    ])
    |> Map.merge(%{said: repair.found, check_name: cut(repair.name)})
  end
end
