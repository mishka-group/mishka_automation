# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubTools do
  @moduledoc """
  Automation's own tools of the MCP hub, on `"hub:tools"` like any extension's
  (`MishkaAutomation.Hub.Tool`, #177): an agent works with the workflows and runs its person may
  see, each tool one existing action of `MishkaAutomation.Workflow` or `MishkaAutomation.Run`,
  run as that person on the key's site, so the actions' own policies and project roles decide.

  See:

    * `workflows.list`: the workflows (`Workflow :read`);
    * `workflows.read`: one workflow by its `id`, with its draft;
    * `runs.read`: one run by its `id`: its state, step and answer.

  Change and run:

    * `workflows.read_graph`, `workflows.apply`, `workflows.undo` and `workflows.check`: the
      workflow builder's draft read, changed step by step (with a dry run), one change taken back
      and its problems listed, through the builder's own session, while a person has turned
      agents on for the workflow (`MishkaAutomation.Builder.Agent`, #204);
    * `workflows.draft`: keeps a whole new draft of a workflow over the stamp the agent read, in
      the same session (`MishkaAutomation.Builder.Agent :draft`), never what runs: the live
      version changes only when a person publishes it;
    * `workflows.dry_run`: tries a workflow's draft in the sandbox (`Run :start` with `sandbox`
      and `draft` fixed), which reaches nothing outside;
    * `runs.start`: starts a run (`Run :start`), as a bot named after the agent's client and in
      the chain of the run a call comes from (`MishkaAutomation.Resources.Changes.HubStart`).

  They are Automation's, so they are in `dev` and `all`, the reads also in `read`. A draft and a
  try in the sandbox run alone, a real start asks a person first, until the site sets the tool's
  policy (alone, ask first, never). Publishing a version,
  answering a card, raising a level and changing a tool's policy are a person's: their derived
  tools (`MishkaAutomation.Hooks.AgentActions`) carry the rule `:person`, so no agent runs them.
  """

  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 10}

  alias MishkaAutomation.Builder.Agent
  alias MishkaAutomation.{Run, Workflow}

  @workflows ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]
  @runs @workflows ++ ["admin:dashboard:automation:run", "admin:api:automation:run"]

  @impl true
  def call(%{tools: tools} = data) when is_list(tools),
    do: {:reply, %{data | tools: tools ++ tools()}}

  def call(data), do: {:reply, data}

  @doc "The tools this plugin adds."
  @spec tools() :: [map()]
  def tools,
    do: [
      %{
        name: "workflows.list",
        resource: Workflow,
        action: :read,
        needs: @workflows,
        summary: "The workflows you may see: their name, state, level and project."
      },
      %{
        name: "workflows.read",
        resource: Workflow,
        action: :read,
        get_by: [:id],
        needs: @workflows,
        summary:
          "One workflow by its id, with its draft: the steps a workflows.draft call changes."
      },
      %{
        name: "runs.read",
        resource: Run,
        action: :read,
        get_by: [:id],
        needs: @runs,
        summary: "One run by its id: its state, the step it is at, its input and its answer."
      },
      %{
        name: "workflows.draft",
        resource: Agent,
        action: :draft,
        default: :alone,
        needs: @workflows,
        summary:
          "Keeps a whole new draft of a workflow over the stamp you read (its draft_revision), in the builder everyone with it open sees. It never changes what runs: a person publishes it."
      },
      %{
        name: "workflows.read_graph",
        resource: Agent,
        action: :read_graph,
        needs: @workflows,
        summary:
          "A workflow's draft as the builder holds it: its groups, steps and pipes by id, its problems, its stamp and the ops workflows.apply takes."
      },
      %{
        name: "workflows.apply",
        resource: Agent,
        action: :apply,
        default: :alone,
        needs: @workflows,
        summary:
          "Changes a workflow's draft step by step in the builder everyone with it open sees, as one undoable step, each op checked by the builder's own forms; dry_run tries it first."
      },
      %{
        name: "workflows.undo",
        resource: Agent,
        action: :undo,
        default: :alone,
        needs: @workflows,
        summary: "Takes back one of your own workflows.apply changes by its step_id."
      },
      %{
        name: "workflows.check",
        resource: Agent,
        action: :read_problems,
        needs: @workflows,
        summary:
          "What stops a workflow's draft from being published, as the builder holds it now, each problem on its step, group or pipe."
      },
      %{
        name: "workflows.dry_run",
        resource: Run,
        action: :start,
        fixed: %{"sandbox" => true, "draft" => true},
        default: :alone,
        needs: @workflows,
        summary:
          "Tries a workflow's draft in the sandbox, which reaches nothing outside; read the run with runs.read."
      },
      %{
        name: "runs.start",
        resource: Run,
        action: :start,
        default: :ask,
        needs: @workflows,
        summary: "Starts a run of a workflow by its id, with its input; read it with runs.read."
      }
    ]
end
