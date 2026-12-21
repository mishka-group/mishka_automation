# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Provider.Anthropic do
  @moduledoc """
  The core provider `anthropic`: Anthropic's API on the Messages wire, with a key. Its models,
  their prices and what each can do come from `llm_db` (`MishkaAutomation.AI.Provider.catalog/1`);
  a model the catalog does not know yet is sent as it is (`MishkaAutomation.AI.Provider.messages_spec/1`).
  """

  use MishkaAutomation.AI.Provider,
    key: "anthropic",
    label: "Anthropic",
    summary: "Claude models through Anthropic's API, with a key.",
    wire: :anthropic,
    needs: :key,
    tone: :a,
    base_url: "https://api.anthropic.com"

  alias MishkaAutomation.AI.Provider

  @impl true
  def models(_provider), do: Provider.catalog(:anthropic)

  @impl true
  def spec(_provider, id) do
    case LLMDB.model(:anthropic, id) do
      {:ok, _known} -> "anthropic:" <> id
      _unknown -> Provider.messages_spec(id)
    end
  end

  @impl true
  def abilities(id), do: Provider.catalog_abilities(:anthropic, id)
end
