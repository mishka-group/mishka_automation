# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Provider.OpenAiCompatible do
  @moduledoc """
  The core provider `openai_compatible` ("other"): any address that speaks the OpenAI
  chat-completions wire or the Anthropic Messages wire, a choice on the row, with a key and the
  row's own base URL. On the OpenAI wire a model is always sent to chat completions as a map
  (`MishkaAutomation.AI.Provider.chat_spec/1`), never to the Responses API ReqLLM picks for a
  model it knows (#7); on the Anthropic wire it is sent to Messages as it is named
  (`MishkaAutomation.AI.Provider.messages_spec/1`).

  Its models are added by hand. A gateway that needs a stable id per conversation names its header
  in the row's `session_header`, and any other header it asks for (none secret) goes in the row's
  `headers`.
  """

  use MishkaAutomation.AI.Provider,
    key: "openai_compatible",
    label: "Another provider",
    summary: "Any address that speaks the OpenAI or the Anthropic wire, with a key.",
    wire: :openai_chat,
    wires: [:anthropic],
    needs: :both,
    tone: :l

  alias MishkaAutomation.AI.Provider

  @impl true
  def models(_provider), do: []

  @impl true
  def spec(%{wire: :anthropic}, id), do: Provider.messages_spec(id)
  def spec(_provider, id), do: Provider.chat_spec(id)

  @impl true
  def abilities(_id), do: %{}
end
