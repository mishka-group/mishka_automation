# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Provider.OpenAi do
  @moduledoc """
  The core provider `openai`: OpenAI's API, with a key. A model `llm_db` knows goes the way ReqLLM
  sends it (the Responses API for the newer models); one it does not know goes on the
  chat-completions wire (`MishkaAutomation.AI.Provider.chat_spec/1`). Its models, their prices and
  what each can do come from `llm_db`.
  """

  use MishkaAutomation.AI.Provider,
    key: "openai",
    label: "OpenAI",
    summary: "GPT models through OpenAI's API, with a key.",
    wire: :openai_responses,
    needs: :key,
    tone: :g,
    base_url: "https://api.openai.com/v1"

  alias MishkaAutomation.AI.Provider

  @impl true
  def models(_provider), do: Provider.catalog(:openai)

  @impl true
  def spec(_provider, id) do
    case LLMDB.model(:openai, id) do
      {:ok, _known} -> "openai:" <> id
      _unknown -> Provider.chat_spec(id)
    end
  end

  @impl true
  def abilities(id), do: Provider.catalog_abilities(:openai, id)

  @impl true
  def embeds(_provider), do: Provider.embedding_catalog(:openai, &("openai:" <> &1))

  @impl true
  def transcribes(_provider), do: Provider.speech_catalog(:openai, &("openai:" <> &1))
end
