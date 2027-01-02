# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Refused do
  @moduledoc """
  The page builder's refusal of an agent's call on a workflow, in the sentence its policy gives
  (`MishkaAutomation.Resources.Actions.BuilderAgent`): agents are off for the workflow, and a person
  turns them on in its editor. Ash AI says only "forbidden" of a policy's refusal, so the agent
  would try again and again; this one says the sentence, code `forbidden`
  (`MishkaAutomation.Hub.Error.because/1`). The page editor's assistant gets its refusals the same way
  (`MishkaAutomation.Builder.PageDetails`, `MishkaAutomation.Builder.NewComponent`).
  """
  use Splode.Error, fields: [:sentence], class: :forbidden

  @type t :: %__MODULE__{}

  @impl true
  def message(%{sentence: sentence}), do: sentence
end

defimpl AshAi.ToToolError, for: MishkaAutomation.Builder.Refused do
  def to_tool_error(%{sentence: sentence}), do: MishkaAutomation.Hub.Error.because(sentence)
end
