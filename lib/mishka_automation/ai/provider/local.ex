# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Provider.Local do
  # NarratorDoc matches words inside others ("server" and "serves"), not a doc that restates the name.
  # credo:disable-for-next-line ExSlop.Check.Readability.NarratorDoc
  @moduledoc """
  The core provider `local`: a model on a server the site runs (Ollama, LM Studio, vLLM), on the
  OpenAI chat-completions wire they all speak, at the address its row must give (Ollama's own is
  `http://localhost:11434/v1`) and with no key. Its models are added by hand with the names the
  server serves; what one can do is learned by its conformance test (#263), so none is claimed
  here. Any of them may embed, named by its id (`nomic-embed-text`): its first answer says the size
  of its vectors. Any of them may write out a recording too (`whisper-large-v3`), on a server that
  answers `POST /audio/transcriptions`, so a recording never leaves it.
  """

  use MishkaAutomation.AI.Provider,
    key: "local",
    label: "A model on your server",
    summary:
      "A model you host with Ollama, LM Studio or vLLM, at an address this site can reach.",
    wire: :openai_chat,
    needs: :address,
    tone: :n

  alias MishkaAutomation.AI.Provider

  @impl true
  def models(_provider), do: []

  @impl true
  def spec(_provider, id), do: Provider.chat_spec(id)

  @impl true
  def abilities(_id), do: %{}

  @impl true
  def embeds(_provider), do: {:any, []}

  @impl true
  def transcribes(_provider), do: {:any, []}
end
