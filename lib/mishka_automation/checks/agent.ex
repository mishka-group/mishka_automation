# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Checks.Agent do
  @moduledoc """
  Checks and learning for an agent over the MCP hub (#420): seven generic actions behind the tools of
  `MishkaAutomation.Hooks.HubTools`, in the group `checks`, run as the person the agent acts for on the
  call's site (`MishkaAutomation.Resources.Actions.ChecksAgent`).

  | Action | Tool | Answers |
  |---|---|---|
  | `:read_packs` | `checks.packs` | the packs, their checks and how each did in 30 days |
  | `:read_findings` | `checks.findings` | what the checks found, kept to what is asked |
  | `:read_finding` | `checks.finding` | one of them, with its rounds and what a person said of it |
  | `:read_week` | `checks.week` | the learning loop's numbers, this week and the one before |
  | `:read_active` | `lessons.active` | the approved lessons whoever works at a place reads, in their order |
  | `:read_lesson` | `lessons.read` | one lesson, what came of it and what its trial found |
  | `:propose_lesson` | `lessons.propose` | keeps a lesson that waits for a person |

  A list holds 20 at most and names the place of its `next` ones, nil at its end.

  ## What stays a person's

  An agent never lets its own work through. Approving, dismissing and retiring a lesson, marking a
  finding as known, and switching off, shrinking or weakening a pack or a check have no tool
  (`MishkaAutomation.Hooks.AgentActions`). A lesson an agent proposes is read by no run until a person
  approves it.

  ## Who reads what

  A policy asks for the names that open the page; the findings, the run of a proposal and the lessons are then
  read as the person by their own policies. Proposing asks for the name that writes in Knowledge.
  """
  use Ash.Resource,
    domain: MishkaAutomation,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshLua.Resource]

  alias MishkaAutomation.Resources.Actions.ChecksAgent, as: Run
  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @readers [
    "admin:dashboard:automation:checks",
    "admin:api:automation:checks",
    "admin:dashboard:automation:workflow",
    "admin:api:automation:workflow"
  ]
  @writers ["admin:dashboard:automation:knowledge:write", "admin:api:automation:knowledge:write"]

  @doc "The names that may call the reads."
  @spec readers() :: [String.t()]
  def readers, do: @readers

  @doc "The names that may propose a lesson."
  @spec writers() :: [String.t()]
  def writers, do: @writers

  lua do
    expose? false
  end

  actions do
    action :read_packs, :map do
      description "The packs of checks of this site, each with its checks: from which profile a check runs (from), what its no does (when_fails), and how it did in the last 30 days."

      argument :pack, :string,
        constraints: [max_length: 120],
        description: "Only the pack of this key."

      argument :from, :integer,
        allow_nil?: false,
        default: 0,
        constraints: [min: 0],
        description: "The place to read on from: the next of the answer before."

      run {Run, step: :packs}
    end

    action :read_findings, :map do
      description "What the checks found, newest first: the new ones that stand, or by state the known, fixed (repaired in a later round), ended or all of them. Read one with checks.finding for how it was fixed."

      argument :state, :atom,
        allow_nil?: false,
        default: :new,
        constraints: [one_of: [:new, :known, :fixed, :ended, :all]]

      argument :check, :string,
        constraints: [max_length: 260],
        description: "Only of this check: its id, as checks.packs names it."

      argument :workflow_id, :uuid
      argument :run_id, :uuid

      argument :words, :string,
        constraints: [max_length: 120],
        description: "Only those that hold these words."

      argument :from, :integer,
        allow_nil?: false,
        default: 0,
        constraints: [min: 0],
        description: "The place to read on from: the next of the answer before."

      run {Run, step: :findings}
    end

    action :read_finding, :map do
      description "One finding: what its check said in each round of the run that met it last, the round that passed, and what a person said of it."
      argument :id, :uuid, allow_nil?: false
      run {Run, step: :finding}
    end

    action :read_week, :map do
      description "The learning loop in numbers, this week and the seven days before: step runs, how many passed every check the first time, refused answers, lessons and prompt versions."
      run {Run, step: :week}
    end

    action :read_active, :map do
      description "The approved lessons whoever works at a place reads, the nearest first, within the site's limit of letters: of a step with workflow_id and step_id, of a workflow, of a repository in its project, of a project. With none of them, those of the whole site."

      argument :workflow_id, :uuid, description: "Its project is read from it."

      argument :step_id, :string,
        constraints: [max_length: 40],
        description: "A step of workflow_id."

      argument :project_id, :uuid, description: "For a place outside a workflow."

      argument :repository, :string,
        constraints: [max_length: 500],
        description:
          "With its code host, such as github.com/owner/name, and its project_id or its workflow_id."

      run {Run, step: :active}
    end

    action :read_lesson, :map do
      description "One lesson: its text, its state (proposed, active, retired), the step it is about, what its trial on the examples found, and the answers approved before it was active and since."
      argument :id, :uuid, allow_nil?: false
      run {Run, step: :lesson}
    end

    action :propose_lesson, :map do
      description "Proposes a lesson for a step from what you saw in a run. It waits for a person: no run reads it until they approve it. The same words for the same step are kept once."

      argument :run_id, :uuid,
        allow_nil?: false,
        description: "The run it was seen in, as runs.read or a finding names it."

      argument :step_id, :string,
        allow_nil?: false,
        constraints: [max_length: 40],
        description: "The step that should do it another way."

      argument :text, :string,
        allow_nil?: false,
        constraints: [min_length: 10, max_length: 300],
        description: "The lesson: what to do, in one or two plain sentences."

      argument :why, :string,
        allow_nil?: false,
        constraints: [min_length: 10, max_length: 200],
        description: "What showed it: what failed, and what passed."

      run {Run, step: :propose}
    end
  end

  policies do
    policy action(:propose_lesson) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action([
             :read_packs,
             :read_findings,
             :read_finding,
             :read_week,
             :read_active,
             :read_lesson
           ]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @readers}
    end
  end
end
