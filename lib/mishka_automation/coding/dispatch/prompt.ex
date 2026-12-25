# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Dispatch.Prompt do
  @moduledoc """
  What the agent of a runner is told when it starts (#24). It says how to work and names the task by
  its id. What is wanted was written by people and other programs, so it never stands here: the agent reads it
  with `tasks.context`, as the words of a task.
  """

  @doc "The words for `task`; other ones when its conversation goes on."
  @spec text(MishkaAutomation.CodingTask.t()) :: String.t()
  def text(%{session: session} = task) when is_binary(session) do
    """
    Go on with the task #{task.id}. #{folder(task)}
    First call the tool tasks.context with this task_id: it says where the task stands and what the last checks said, when they said no. If you asked a person something, call tasks.ask again with the same words to hear the answer.
    #{ending()}
    """
  end

  def text(task) do
    """
    You do one task of a site, and nobody sits at the keyboard. Its tools are on the MCP server you have.
    The task is #{task.id}. First call the tool tasks.context with this task_id: it says what is wanted and how to work. #{folder(task)}
    #{ending()}
    """
  end

  defp folder(%{repository: nil}),
    do: "The folder you are in is empty and yours: write your files there."

  defp folder(task) do
    "The folder you are in is your copy of the repository, on the branch #{task.branch}. " <>
      "Do not clone it, do not change the branch and do not push. Commit your work there."
  end

  defp ending do
    "When the work is done, call tasks.submit and do what it says until it says that the task is over. " <>
      "If you cannot do it, call tasks.release and say why. Do not end before one of the two."
  end
end
