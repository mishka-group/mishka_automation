# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Chunker.Fixed do
  @moduledoc """
  The core chunker `fixed`: by size only, for a text with no structure (a transcript, a log).
  Every block's words run together and are cut every `target` tokens, each piece starting with
  the last `overlap` tokens of the one before. No piece has a heading path.
  """
  use MishkaAutomation.Knowledge.Chunker,
    key: "fixed",
    label: "By size",
    summary: "Cuts every 300 tokens, whatever the text's structure."

  alias MishkaAutomation.Knowledge.Chunker.Structure
  alias MishkaAutomation.Knowledge.Tokens

  @impl true
  def chunk(blocks, settings) do
    blocks
    |> Enum.map_join(" ", &text/1)
    |> String.trim()
    |> words(settings)
  end

  defp words("", _settings), do: []

  defp words(text, settings) do
    text
    |> Structure.cut_words(settings.target)
    |> Enum.reduce({[], nil}, fn part, {pieces, before} ->
      piece = overlapped(part, before, settings)
      {[piece | pieces], piece}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp overlapped(part, nil, _settings), do: %{text: part, heading_path: [], overlap: 0}

  defp overlapped(part, before, settings) do
    carried =
      before.text
      |> Tokens.words()
      |> Enum.take(-Tokens.words_for(settings.overlap))
      |> Enum.join(" ")

    joined = carried <> " " <> part

    case carried != "" and Tokens.estimate(joined) <= settings.max do
      true -> %{text: joined, heading_path: [], overlap: String.length(carried) + 1}
      false -> %{text: part, heading_path: [], overlap: 0}
    end
  end

  defp text(%{type: :list, items: items}), do: Enum.join(items, " ")

  defp text(%{type: :table, header: header, rows: rows}),
    do: Enum.map_join(List.wrap(header && [header]) ++ rows, " ", &Enum.join(&1, " "))

  defp text(%{text: text}), do: text
end
