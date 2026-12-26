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

  On the OpenAI wire any model may embed, by its id (`POST /embeddings` at the row's address); the
  ones `llm_db` lists at that address are offered by name. A row on the Anthropic wire embeds too
  when its service has an OpenAI address on the same host, typed on the row or known to `llm_db`
  (`MishkaAutomation.AI.Provider.embeds_at/1`): OpenCode Go does. A row at Cohere's address
  (`https://api.cohere.ai/compatibility/v1`) reranks with Cohere's rerank models.

  On the OpenAI wire any model may write out a recording too, by its id (`POST
  /audio/transcriptions` at the row's address); the ones `llm_db` lists there are offered by name
  (Groq's Whisper at `https://api.groq.com/openai/v1`). OpenRouter takes a recording in a shape of
  its own, which ReqLLM sends for the models it lists there.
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

  @impl true
  def embeds(provider) do
    case {Provider.embeds_at(provider), provider} do
      {nil, %{wire: :anthropic}} -> []
      {nil, %{base_url: url}} -> {:any, embeds_listed(url)}
      {url, _provider} -> {:any, embeds_listed(url)}
    end
  end

  @impl true
  defdelegate embeds_at(provider), to: Provider

  defp embeds_listed(url) do
    case Provider.listed_at(url) do
      nil -> []
      listed -> Provider.embedding_catalog(listed, &Provider.embedding_spec/1)
    end
  end

  @impl true
  def transcribes(%{wire: :anthropic}), do: []

  def transcribes(%{base_url: url}) do
    case Provider.listed_at(url) do
      nil -> {:any, []}
      :openrouter -> Provider.speech_catalog(:openrouter, &("openrouter:" <> &1))
      listed -> {:any, Provider.speech_catalog(listed, &Provider.speech_spec/1)}
    end
  end

  @impl true
  def reranks(%{base_url: url}) do
    case cohere(url) do
      nil ->
        []

      address ->
        for model <- Provider.rerank_catalog(:cohere, &("cohere:" <> &1)),
            do: Map.put(model, :base_url, address)
    end
  end

  # Cohere reranks at the root of its host, whatever path its chat address has.
  defp cohere(url) when is_binary(url) do
    case URI.parse(url) do
      %URI{host: host} = uri when host in ["api.cohere.com", "api.cohere.ai"] ->
        URI.to_string(%{uri | path: nil, query: nil, fragment: nil})

      _other ->
        nil
    end
  end

  defp cohere(_none), do: nil
end
