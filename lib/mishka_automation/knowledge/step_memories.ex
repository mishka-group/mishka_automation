# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.StepMemories do
  @moduledoc """
  Which memories a Knowledge step reads and which one it writes (#241), from what the step names
  and what its workflow names (`MishkaAutomation.Workflow.Definition.Knowledge`): the one rule the
  steps, the builder's inspector ("Knowledge it reads", "Knowledge it writes") and the workflow
  page's "Knowledge it reads" share. Pure: the person's rights are the reader's, applied by search
  and by the note's own policies.

    * `reads/2`: the step's memories, kept to the workflow's when the workflow names some (a step
      narrows, never widens), or the workflow's, or `nil`: every memory the run may read.
    * `writes/2`: the step's memory, or the workflow's, or `nil`: the project's memory.
  """

  @doc """
  The memories a search step reads, `nil` being every one the run may read.

      iex> MishkaAutomation.Knowledge.StepMemories.reads([], [])
      nil
      iex> MishkaAutomation.Knowledge.StepMemories.reads(["a"], [])
      ["a"]
      iex> MishkaAutomation.Knowledge.StepMemories.reads([], ["a", "b"])
      ["a", "b"]
      iex> MishkaAutomation.Knowledge.StepMemories.reads(["b", "c"], ["a", "b"])
      ["b"]
  """
  @spec reads([String.t()] | nil, [String.t()] | nil) :: [String.t()] | nil
  def reads(step, workflow), do: narrowed(List.wrap(step), List.wrap(workflow))

  defp narrowed([], []), do: nil
  defp narrowed(step, []), do: step
  defp narrowed([], workflow), do: workflow
  defp narrowed(step, workflow), do: Enum.filter(step, &(&1 in workflow))

  @doc """
  The memory a save step keeps its note in, `nil` being its project's memory.

      iex> MishkaAutomation.Knowledge.StepMemories.writes(nil, nil)
      nil
      iex> MishkaAutomation.Knowledge.StepMemories.writes(nil, "w")
      "w"
      iex> MishkaAutomation.Knowledge.StepMemories.writes("s", "w")
      "s"
  """
  @spec writes(String.t() | nil, String.t() | nil) :: String.t() | nil
  def writes(step, _workflow) when is_binary(step) and step != "", do: step
  def writes(_step, workflow) when is_binary(workflow) and workflow != "", do: workflow
  def writes(_step, _workflow), do: nil
end
