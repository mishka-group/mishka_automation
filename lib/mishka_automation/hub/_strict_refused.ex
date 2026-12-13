# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Strict.Refused do
  @moduledoc """
  A call's input the hub refused (`MishkaAutomation.Hub.Strict`): `:sentence` says what was
  wrong, in the words `MishkaAutomation.Hub.Strict.sentence/3` and the door give it. A fixed
  tool of `MishkaAutomation.HubDoor` answers it as its action's error, so Ash AI answers the
  agent a tool error (`isError: true`) whose only text is the sentence (`AshAi.ToToolError`),
  as the MCP spec asks of input a tool does not take, the same as a refusal of Ash AI's
  `tool_argument_transformer`.
  """

  use Splode.Error, fields: [:sentence], class: :invalid

  @type t :: %__MODULE__{}

  @impl true
  def message(%{sentence: sentence}), do: sentence
end

defimpl AshAi.ToToolError, for: MishkaAutomation.Hub.Strict.Refused do
  def to_tool_error(%{sentence: sentence}), do: sentence
end
