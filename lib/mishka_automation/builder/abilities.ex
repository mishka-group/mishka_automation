# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Abilities do
  @moduledoc """
  Every way a person changes a workflow in its editor and on its own page, each with the way an AI does the
  same (#451): one list for the editor, its assistant (`MishkaAutomation.AI.Assistant`) and the agents of the
  MCP hub (`MishkaAutomation.Hooks.HubTools`). `abilities_test.exs` holds it against the forms, the canvas ops,
  the ops of `workflows.apply` and the tools there are, so a new form of the editor fails it until an AI can
  do the same or the reason why not stands here.

  | Way | Means |
  |---|---|
  | `{:op, names}` | ops of `workflows.apply` (`MishkaAutomation.Builder.AgentOp`), which run the form's own action |
  | `{:tool, names}` | tools of the hub the assistant has too |
  | `{:outside, names, why}` | a tool an agent outside has, and why the assistant has not |
  | `{:person, why}` | only a person, on purpose |
  | `{:looks, why}` | it changes nothing |
  | `{:not_yet, why}` | nothing speaks against it, and no AI can do it yet |

  A form of a step type's own Setup (`c:MishkaAutomation.StepType.setup_form/0`) is `set_up_step` by itself and
  is not listed, unless Automation ships it.
  """
  alias MishkaAutomation.{Builder, Coding}
  alias MishkaAutomation.Workflow.Page

  @type way ::
          {:op, [String.t()]}
          | {:tool, [String.t()]}
          | {:outside, [String.t()], String.t()}
          | {:person, String.t()}
          | {:looks, String.t()}
          | {:not_yet, String.t()}

  @asks "it asks a person first, and the assistant of a workflow has no card for that yet"
  @lowers "its level is not the draft's: the assistant lowers a group's, and says where a person lowers the workflow's"
  @level "more would run without a person"
  @memory "it is the server's memory, which every other workflow shares"

  @doc "The forms of the editor."
  @spec forms() :: %{module() => way()}
  def forms do
    step = {:op, ["set_up_step"]}

    %{
      Builder.Rename => {:op, ["rename_step", "rename_group"]},
      Builder.MoveStep => {:op, ["move_step"]},
      Builder.ValuePick => step,
      Builder.AddPipe => {:op, ["add_pipe"]},
      Builder.StepSetup => step,
      Builder.ConditionSetup => step,
      Builder.ScriptSetup => step,
      Builder.AskSetup => step,
      Builder.NotifySetup => step,
      Builder.EmailSetup => step,
      Builder.KnowledgeSetup => step,
      Builder.StepGuard => step,
      Builder.StepChecks => step,
      Builder.StepSandbox => step,
      Coding.Hosts.GitHub.PullRequestSetup => step,
      Coding.Step.SessionSetup => step,
      Builder.ScheduleSetup => {:op, ["set_trigger", "add_start"]},
      Builder.RunLimit => {:op, ["set_run_limit"]},
      Builder.WorkflowInputs => {:op, ["set_inputs"]},
      Builder.GroupSetup => {:op, ["set_up_group"]},
      Builder.PipeRule => {:op, ["set_up_pipe"]},
      Builder.PipeSetup => {:op, ["set_up_pipe"]},
      Builder.RenameWorkflow => {:tool, ["workflows.rename"]},
      Builder.TryDraft => {:tool, ["workflows.try"]},
      Builder.WorkflowKnowledge =>
        {:not_yet,
         "a step names the memories it reads with set_up_step; the workflow's own choice has no op"},
      Builder.TellOwner => {:outside, ["automation:workflow:update_settings"], @asks},
      Builder.ScriptTry =>
        {:looks, "one run of a script on a sample; workflows.try runs the whole draft"},
      Builder.ScriptHelpSearch => {:looks, "the search of the Lua help"},
      Builder.CompareVersions => {:looks, "two versions side by side"},
      Builder.PublishNote => {:person, "a publish changes what really runs"},
      Builder.RollBack =>
        {:person, "it publishes an older version, which changes what really runs"}
    }
  end

  @doc "The forms of a workflow's own page, and of the list of them."
  @spec page_forms() :: %{module() => way()}
  def page_forms do
    %{
      Page.SettingsForm => {:outside, ["automation:workflow:update_settings"], @asks},
      Page.LowerForm => {:outside, ["automation:workflow:lower_level"], @lowers},
      Page.LowerManyForm => {:outside, ["automation:workflow:lower_level"], @lowers},
      Page.MoveForm => {:outside, ["automation:workflow:move"], @asks},
      Page.AskForm => {:person, @level},
      Page.RaiseForm => {:person, @level},
      Page.OwnRuleForm => {:person, @level},
      Page.PublishForm => {:person, "a publish changes what really runs"},
      Page.MemoryCapForm => {:person, @memory},
      Page.MemoryLimitsForm => {:person, @memory}
    }
  end

  @doc "What the canvas does to its graph by itself (`MishkaCmsBuilder.Graph.Op.kinds/0`): the presses of the library, the drags and the keys."
  @spec canvas() :: %{atom() => way()}
  def canvas do
    %{
      add_container: {:op, ["add_group", "add_start", "copy_parts"]},
      add_node: {:op, ["add_step", "add_start", "copy_parts"]},
      add_edge: {:op, ["add_pipe", "copy_parts"]},
      move_node: {:op, ["move_step"]},
      nest: {:op, ["set_up_group"]},
      rename: {:op, ["rename_step", "rename_group"]},
      set_data: {:op, ["set_up_step", "set_up_group", "set_trigger", "set_run_limit"]},
      set_edge: {:op, ["set_up_pipe"]},
      move_edge: {:op, ["move_pipe"]},
      remove_node: {:op, ["remove_step"]},
      remove_container: {:op, ["remove_group"]},
      remove_edge: {:op, ["remove_pipe"]},
      replace: {:op, ["remove_start", "set_inputs"]},
      place: {:looks, "where a card stands on the canvas; a new part gets a free place by itself"}
    }
  end

  @doc """
  What no form or op of the editor is, yet a person does to a workflow there: the presses of its menus and
  windows, by a name of its own.
  """
  @spec presses() :: %{String.t() => way()}
  def presses do
    %{
      "undo" => {:tool, ["workflows.undo"]},
      "the Audit" => {:tool, ["workflows.check"]},
      "the library's search" => {:tool, ["workflows.step_types"]},
      "the Code view" =>
        {:outside, ["workflows.draft"],
         "a whole draft replaces what a person just did, and an assistant beside them makes one change at a time"},
      "duplicate" => {:outside, ["automation:workflow:duplicate"], @asks},
      "pause" => {:outside, ["automation:workflow:pause"], @asks},
      "resume" => {:outside, ["automation:workflow:resume"], @asks},
      "archive" => {:outside, ["automation:workflow:archive"], @asks},
      "start a real run" => {:outside, ["runs.start"], "it reaches outside and spends money"},
      "a share of the runs for a new version" => {:person, "it changes what really runs"},
      "a connection, a key or a webhook's secret" =>
        {:person, "a secret must not pass through a model"},
      "a budget" => {:person, "it decides what may be spent"},
      "a decision card" => {:person, "the card is there to ask a person"},
      "delete for good" => {:person, "nothing brings it back"}
    }
  end

  @doc "Every way, by the form, the kind of op or the press it is about."
  @spec all() :: %{(module() | atom() | String.t()) => way()}
  def all, do: Enum.reduce([forms(), page_forms(), canvas(), presses()], &Map.merge/2)

  @doc "A way in a sentence: how an agent does it, or why it does not."
  @spec said(way()) :: String.t()
  def said({:op, ops}), do: "an agent does it with workflows.apply: #{Enum.join(ops, ", ")}"
  def said({:tool, tools}), do: "an agent does it with #{Enum.join(tools, ", ")}"
  def said({:outside, tools, _why}), do: said({:tool, tools})
  def said({_person_looks_or_not_yet, why}), do: why
end
