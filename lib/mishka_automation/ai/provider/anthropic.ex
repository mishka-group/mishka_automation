# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Provider.Anthropic do
  @moduledoc """
  The core provider `anthropic`: Anthropic's API on the Messages wire, with a key. Its models,
  their prices and what each can do come from `llm_db` (`MishkaAutomation.AI.Provider.catalog/1`);
  a model the catalog does not know yet is sent as it is (`MishkaAutomation.AI.Provider.messages_spec/1`).
  Each family says in a few words what it is good at.

  `server_fallback/1` holds Anthropic's list of the models that may take over a refused request of
  each model (<https://platform.claude.com/docs/en/build-with-claude/refusals-and-fallback/reference/fallback-models>);
  a model that is not in it (Claude Haiku 5.5) has no server-side fallback.
  """

  use MishkaAutomation.AI.Provider,
    key: "anthropic",
    label: "Anthropic",
    summary: "Claude models through Anthropic's API, with a key.",
    wire: :anthropic,
    needs: :key,
    tone: :a,
    base_url: "https://api.anthropic.com"

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Provider

  @server_fallback %{
    "claude-fable-5-2" => ["claude-fable-5-1", "claude-opus-5", "claude-opus-4-8"],
    "claude-fable-5-1" => ["claude-opus-5", "claude-opus-4-8"],
    "claude-fable-5" => ["claude-opus-5", "claude-opus-4-8"],
    "claude-opus-5-6" => ["claude-opus-5-5", "claude-opus-5", "claude-opus-4-8"],
    "claude-opus-5-5" => ["claude-opus-5", "claude-opus-4-8"],
    "claude-opus-5" => ["claude-opus-4-8"],
    "claude-sonnet-5-6" => ["claude-sonnet-5-5", "claude-sonnet-5"],
    "claude-sonnet-5-5" => ["claude-sonnet-5"]
  }

  @impl true
  def models(_provider) do
    for model <- Provider.catalog(:anthropic) do
      case good_at(Provider.family(model.id)) do
        nil -> model
        good -> Map.put(model, :good_at, good)
      end
    end
  end

  defp good_at("claude-fable"), do: gettext("The hardest work")
  defp good_at("claude-opus"), do: gettext("Strong and careful")
  defp good_at("claude-sonnet"), do: gettext("Good writing at a fair price")
  defp good_at("claude-haiku"), do: gettext("Fast and cheap")
  defp good_at(_family), do: nil

  @impl true
  def spec(_provider, id) do
    case LLMDB.model(:anthropic, id) do
      {:ok, _known} -> "anthropic:" <> id
      _unknown -> Provider.messages_spec(id)
    end
  end

  @impl true
  def abilities(id), do: Provider.catalog_abilities(:anthropic, id)

  @impl true
  def server_fallback(id), do: Map.get(@server_fallback, id, [])
end
