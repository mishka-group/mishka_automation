# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Agent do
  @moduledoc """
  An agent in the workflow builder (#204, ADR 0031): it reads a workflow's draft as the builder
  holds it, changes it step by step, tries a change first, takes one of its own changes back,
  lists what stops a publish, keeps a whole new draft, tries the draft and names the workflow. Seven generic
  actions, the hub's `workflows.read_graph`, `workflows.apply`, `workflows.undo`, `workflows.check`,
  `workflows.draft`, `workflows.try` and `workflows.rename` (`MishkaAutomation.Hooks.HubTools`).

  | Action | Tool | Runs |
  |---|---|---|
  | `:read_graph` | `workflows.read_graph` | `MishkaCmsBuilder.AgentKindDocument :read_kind` |
  | `:apply` | `workflows.apply` | `MishkaAutomation.Builder.AgentOp.graph_ops/3` for each op, then `:apply_ops` |
  | `:undo` | `workflows.undo` | `:undo` |
  | `:read_problems` | `workflows.check` | `:check` |
  | `:draft` | `workflows.draft` | one `replace` through `:apply_ops`, after the stamp |
  | `:rename` | `workflows.rename` | `MishkaAutomation.Builder.RenameWorkflow`, the window of the builder's title |
  | `:try` | `workflows.try` | `MishkaAutomation.Builder.Trial.run/4`: one run in the sandbox, and its end |

  ## The builder's own session

  Every change is the builder's `MishkaCmsBuilder.AgentKindDocument`'s, on the workflow kind
  (`MishkaAutomationWeb.Builder.WorkflowKind`): it goes into the session of whoever holds the
  draft, so the holder and everyone watching see it land, as one undo step whose History row names
  the agent, kept in `MishkaCmsBuilder.Presence` on the workflow, and saved as the builder saves.
  Its ops pass the kind's `check/3` (`MishkaAutomationWeb.Builder.Document`): the rules of #33, Lua
  only with the script permission (`MishkaAutomation.Resources.Validations.ScriptWriter`), and,
  for an agent, no level and no limit of the workflow raised.

  `:apply` takes Automation's own ops (`MishkaAutomation.Builder.AgentOp`), each made by the same
  form or function the canvas runs for a person, in order: an op may name a step an earlier op of
  the same call added. A refused op names its place and its field (`ops.2.settings: URL is
  required.`), up to eight of them at once, and nothing is changed. `dry_run: true` makes nothing: it answers the document as it
  would be, the parts touched and the problems.

  `:draft` keeps a whole draft (`MishkaAutomation.Workflow.Draft`) only over the `stamp` it read:
  the workflow's `draft_revision` (`workflows.read`, `workflows.read_graph`). Another stamp is
  refused, the open builder keeps its work and the agent reads the draft again. The draft's `meta`
  (the workflow's name and what it does) stays the workflow's, as in the builder: a rename is
  `workflows.rename`.

  ## Who may

  Each action runs the builder's own action as the caller, so its policy decides: the workflow
  area's permission (`admin:dashboard:automation:workflow`, the kind's `permissions`), and agents
  turned on for this workflow by a person in the builder's Assistant tab
  (`MishkaCmsBuilder.AgentAccess`); while they are off, every action is refused with the sentence
  that says so. The workflow is read by the builder's `load/1` as the caller: a site user's agent
  reaches only its own site's workflows, a master's any site's through the hub's `site` option.
  Publishing is a person's (`Workflow :publish` carries the `:person` rule,
  `MishkaAutomation.Hooks.AgentActions`): no action here
  publishes or goes live.
  """
  use Ash.Resource, domain: MishkaAutomation

  alias MishkaAutomation.Resources.Actions.BuilderAgent, as: Run

  actions do
    action :read_graph, :map do
      description "Reads a workflow's draft as the builder holds it: its groups, steps and pipes with their ids, the problems that stop a publish, its stamp, and the ops apply takes with the keys each needs."

      argument :id, :uuid, allow_nil?: false
      run {Run, step: :read}
    end

    action :apply, :map do
      description "Changes a workflow's draft in the builder everyone with it open sees, as one undoable step named by label: ops are add_step, set_up_step, rename_step, move_step, remove_step, add_group, set_up_group, rename_group, remove_group, add_pipe, set_up_pipe, remove_pipe, copy_parts, move_pipe, set_trigger, add_start, remove_start, set_inputs and set_run_limit (read_graph answers the keys each needs). An op the builder's forms refuse refuses them all, with its place and field. What the ops leave together is judged too: mended says what was put right beside them, such as the start joined to its first group, and left what the person should hear, such as a step that reads all a webhook sends. Answers the change_id for undo and the problems. With dry_run true nothing changes: it answers the draft as it would be, the parts touched and the problems."

      argument :id, :uuid, allow_nil?: false
      argument :label, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 160]

      argument :ops, {:array, :map},
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 200]

      argument :dry_run, :boolean, allow_nil?: false, default: false
      run {Run, step: :apply}
    end

    action :undo, :map do
      description "Takes back one of your own changes to a workflow's draft, by the change_id apply answered, while it is still the newest change in the builder. The assistant of the editor leaves change_id out: it takes back what its last answer changed."

      argument :id, :uuid, allow_nil?: false
      argument :change_id, :uuid
      run {Run, step: :undo}
    end

    action :rename, :map do
      description "Changes what a workflow is called and the sentence of what it does, for its live version too; leave out the one that stays. Answers both as they are now. It is no undo step: to take it back, call it again with the old words."

      argument :id, :uuid, allow_nil?: false
      argument :name, :string, constraints: [min_length: 1, max_length: 120]
      argument :description, :string, constraints: [min_length: 1, max_length: 200]
      run {Run, step: :rename}
    end

    action :read_problems, :map do
      description "Lists what stops a workflow's draft from being published, as the builder holds it now: each problem's level, message and the step, group or pipe it is on."

      argument :id, :uuid, allow_nil?: false
      run {Run, step: :check}
    end

    action :try, :map do
      description "Tries a workflow's draft in the sandbox with input and waits for its end: state, and each step's state (done, written: written down and not done, answered: by the sandbox in a person's place, failed, waits, skipped: not reached) with its detail. Nothing reaches anyone outside and no model is asked. A draft with a step set to run for real is tried by a person only."

      argument :id, :uuid, allow_nil?: false
      argument :input, :map, allow_nil?: false, default: %{}
      run {Run, step: :try}
    end

    action :draft, :map do
      description "Keeps a whole new draft of a workflow, in the builder everyone with it open sees, as one undoable step, only over the stamp you read (draft_revision); with another stamp nothing changes and you read it again. Its meta (the name), how it runs (limits.run_mode) and how long a run may take (limits.max_run_seconds) stay the workflow's; left_out names what was not taken over. It never changes what runs: a person publishes it."

      argument :id, :uuid, allow_nil?: false
      argument :draft, :map, allow_nil?: false
      argument :stamp, :integer, allow_nil?: false, constraints: [min: 0]
      run {Run, step: :draft}
    end
  end
end
