# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Provider.Google do
  @moduledoc """
  The core provider `google`: Gemini models through Google's Gemini API, with a key. Its models,
  their prices and what each can do come from `llm_db`.
  """

  use MishkaAutomation.AI.Provider,
    key: "google",
    label: "Google",
    summary: "Gemini models through Google's Gemini API, with a key.",
    wire: :google,
    needs: :key,
    tone: :b,
    base_url: "https://generativelanguage.googleapis.com"

  alias MishkaAutomation.AI.Provider

  @impl true
  def models(_provider), do: Provider.catalog(:google)

  @impl true
  def spec(_provider, id), do: "google:" <> id

  @impl true
  def abilities(id), do: Provider.catalog_abilities(:google, id)

  @impl true
  def embeds(_provider), do: Provider.embedding_catalog(:google, &("google:" <> &1))
end
