# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Stage do
  @moduledoc """
  The six stages of a coding task, in order, and the state of an agent that works in one.
  """

  @stages [:reproduce, :fix, :checks, :evidence, :review, :pull_request]

  @doc "The stages, in order."
  @spec all() :: [atom()]
  def all, do: @stages

  @doc "What a task that works in `stage` is doing."
  @spec state(atom()) :: atom()
  def state(:reproduce), do: :planning
  def state(:fix), do: :writing
  def state(:pull_request), do: :opening
  def state(_checked), do: :checking
end
