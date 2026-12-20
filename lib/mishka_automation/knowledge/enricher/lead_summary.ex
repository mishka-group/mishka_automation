# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Enricher.LeadSummary do
  @moduledoc """
  The core enricher `lead_summary`: an item with no summary gets its first sentences, up to 300
  characters, cut at a word. A summary a person wrote is kept.
  """
  use MishkaAutomation.Knowledge.Enricher,
    key: "lead_summary",
    label: "First lines",
    summary: "Keeps a text's first sentences as its summary when it has none."

  @limit 300

  @impl true
  def enrich(%{summary: summary} = facts, pieces, _context) when summary in [nil, ""] do
    case pieces |> Enum.map_join(" ", &own/1) |> lead() do
      "" -> facts
      lead -> %{facts | summary: lead}
    end
  end

  def enrich(facts, _pieces, _context), do: facts

  defp own(%{text: text, overlap: overlap}), do: String.slice(text, overlap..-1//1)
  defp own(%{text: text}), do: text

  @doc """
  The first sentences of `text` that fit in 300 characters; the first 300 cut at a word when its
  first sentence is longer.

      iex> MishkaAutomation.Knowledge.Enricher.LeadSummary.lead("Refunds take 14 days. Ask the desk.")
      "Refunds take 14 days. Ask the desk."
  """
  @spec lead(String.t()) :: String.t()
  def lead(text) do
    text = text |> String.split() |> Enum.join(" ")

    text
    |> String.split(~r/(?<=[.!?؟。])\s+/u, trim: true)
    |> Enum.reduce_while("", fn sentence, kept ->
      joined = String.trim(kept <> " " <> sentence)
      if String.length(joined) <= @limit, do: {:cont, joined}, else: {:halt, kept}
    end)
    |> case do
      "" -> cut(text)
      kept -> kept
    end
  end

  defp cut(text) do
    case String.length(text) <= @limit do
      true ->
        text

      false ->
        text |> String.slice(0, @limit) |> String.replace(~r/\s+\S*\z/u, "") |> Kernel.<>("…")
    end
  end
end
