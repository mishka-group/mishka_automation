# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Agent do
  @moduledoc """
  The `tasks.*` tools of a coding agent over the MCP hub (#40, `MishkaAutomation.Hooks.CodingTools`),
  each one generic action that `MishkaAutomation.Coding.Tasks.Tool` runs. The agent that calls is
  known by its hub client, which is a paired machine (`MishkaAutomation.CodingMachine`): a call that
  did not come through the hub finds no machine and does nothing.

  Every answer about a task the agent has may carry `messages`, what people wrote to it since its
  last call.

  No policy here: a machine reaches only the tasks it may take and the ones it holds. A Lua script step
  never reaches them (`expose? false`): it is no machine.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [AshLua.Resource]

  alias MishkaAutomation.Coding.Tasks.Tool

  lua do
    expose? false
  end

  actions do
    action :read_ready, :map do
      description "Lists the coding tasks this machine may take, the oldest first (ready), and the ones it has (yours). A task a person names is found here, by its title, whatever workflow made it: never look for it in the workflows. why says what keeps it from taking one now."

      argument :repository, :string,
        constraints: [max_length: 200],
        description: "Only the tasks of this repository."

      argument :title, :string,
        constraints: [max_length: 200],
        description: "Only the tasks with these words in their title."

      run Tool
    end

    action :claim_task, :map do
      description "Takes one ready task: the one you name, or the oldest you may take. Only one agent holds a task, so a second claim is refused. The claim ends when you call nothing about the task for 30 minutes."

      argument :task_id, :uuid,
        description: "The task, as tasks.list gave it. Leave it out to take the next one."

      run Tool
    end

    action :read_context, :map do
      description "What you need for a task you claimed: what is wanted, the input to work with, the shape your output must have, how to work and, when it has a repository, its branch and the checks it must pass. skills are the rules of the site you follow."
      argument :task_id, :uuid, allow_nil?: false, description: "The task you claimed."
      run Tool
    end

    action :read_skill, :map do
      description "Reads one file of a skill of your task: one its files name in tasks.context, or SKILL.md, its instructions. A long one comes in parts."
      argument :task_id, :uuid, allow_nil?: false, description: "The task you claimed."

      argument :skill, :string,
        allow_nil?: false,
        constraints: [max_length: 40],
        description: "The skill's name, as tasks.context gives it."

      argument :path, :string,
        allow_nil?: false,
        default: "SKILL.md",
        constraints: [max_length: 200],
        description: "The file's path, as its skill names it."

      argument :part, :integer,
        allow_nil?: false,
        default: 1,
        constraints: [min: 1],
        description: "Which part of a long file."

      run Tool
    end

    action :add_progress, :map do
      description "Writes one line to the log of your task, so people can follow it. Say in a few words what you just did or do next."
      argument :task_id, :uuid, allow_nil?: false, description: "The task you claimed."

      argument :text, :string,
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 1000],
        description: "One line."

      argument :doing, :atom,
        constraints: [one_of: [:planning, :writing]],
        description:
          "planning while you read and reproduce, writing once you change files. Give it when it changes."

      run Tool
    end

    action :ask_person, :map do
      description "Asks a person: before you do something you are not allowed to do alone (wants yes), or for something only a person knows (wants words). It waits up to wait_seconds; while answer is waiting, call again with the same words. A yes is for once."
      argument :task_id, :uuid, allow_nil?: false, description: "The task you claimed."

      argument :what, :string,
        allow_nil?: false,
        constraints: [min_length: 3, max_length: 1000],
        description: "What you want to do or know, exactly."

      argument :why, :string,
        constraints: [max_length: 1000],
        description: "Why the task needs it."

      argument :wants, :atom,
        allow_nil?: false,
        default: :yes,
        constraints: [one_of: [:yes, :words]],
        description:
          "yes to be allowed something, words for a question a person answers in their own words."

      argument :wait_seconds, :integer,
        allow_nil?: false,
        default: 20,
        constraints: [min: 0, max: 25],
        description: "How long to wait for the answer."

      run Tool
    end

    action :release_task, :map do
      description "Gives a task you cannot do back, with the reason. Another agent may take it, and people read why. You are not offered it again."
      argument :task_id, :uuid, allow_nil?: false, description: "The task you claimed."

      argument :why, :string,
        allow_nil?: false,
        constraints: [min_length: 3, max_length: 1000],
        description: "What kept you from it, so a person can change it."

      run Tool
    end

    action :submit_work, :map do
      description "Hands your work in. The site runs its checks; you cannot pass your own work."
      argument :task_id, :uuid, allow_nil?: false, description: "The task you claimed."

      argument :summary, :string,
        allow_nil?: false,
        constraints: [min_length: 3, max_length: 1000],
        description: "What you did, in a few words."

      argument :answer, :string,
        constraints: [max_length: 100_000, trim?: false],
        description:
          "Your final answer, whole, when the task asks for one. The next step of a workflow reads it. The summary when you give none."

      argument :output, :map,
        allow_nil?: false,
        default: %{},
        description: "The values output_shape of tasks.context names, by name."

      argument :files, {:array, :map},
        allow_nil?: false,
        default: [],
        constraints: [max_length: 20],
        description:
          "Only for a task with no repository: each file as an object with name (such as out/report.md) and text."

      run Tool
    end
  end
end
