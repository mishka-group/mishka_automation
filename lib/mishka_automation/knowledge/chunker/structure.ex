# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Chunker.Structure do
  @moduledoc """
  The core chunker `structure`, the default. It cuts at headings first: a heading starts a new
  section, and every piece of a section keeps the section's heading path ("Billing > Refunds").
  Inside a section it packs paragraphs and list items up to `target` tokens; a paragraph over
  `target` is cut at its sentences, and a sentence over `max` at its words. Neighbouring text
  pieces of one section share `overlap` tokens: a piece starts with the last words of the one
  before, and says how many characters of it do (`overlap`).

  A table and a code block are pieces of their own, never mixed with text and never cut in the
  middle of a row or a line: a table's pieces each start with its header row, a code block's are
  whole lines. Only a single row or line over `max` is cut, at its words, since no piece may be
  over `max`.

  A piece under `least` tokens says nothing alone ("(since 1.15.0)"), so it joins the one after it under the same heading, or
  the one before when it is the last, in front of a table or a code block too. One that is all its heading has stays as it is.
  """
  use MishkaAutomation.Knowledge.Chunker,
    key: "structure",
    label: "By structure",
    summary: "Cuts at headings, then paragraphs, then sentences, about 300 tokens a piece."

  alias MishkaAutomation.Knowledge.Tokens

  @impl true
  def chunk(blocks, settings) do
    blocks
    |> sections()
    |> Enum.flat_map(fn {path, blocks} ->
      blocks
      |> section(settings)
      |> joined(settings)
      |> Enum.map(&Map.put(&1, :heading_path, path))
    end)
  end

  # No piece of a section under `least` beside another it fits in.
  defp joined([small, next | rest], settings) do
    with true <- small?(small, settings),
         %{} = both <- fitting(small, next, settings.max) do
      joined([both | rest], settings)
    else
      _stays -> [small | joined([next | rest], settings)] |> last_joined(settings)
    end
  end

  defp joined(pieces, _settings), do: pieces

  defp last_joined([before, last] = pieces, settings) do
    with true <- small?(last, settings),
         %{} = both <- fitting(before, last, settings.max) do
      [both]
    else
      _stays -> pieces
    end
  end

  defp last_joined(pieces, _settings), do: pieces

  defp small?(%{text: text}, settings), do: Tokens.estimate(text) < settings.least

  # The second's words that only repeat the first's end are not said again.
  defp fitting(first, second, most) do
    text = first.text <> "\n\n" <> String.slice(second.text, second.overlap..-1//1)
    if Tokens.estimate(text) <= most, do: %{text: text, overlap: first.overlap}
  end

  # The blocks between headings, each run with the heading path above it.
  defp sections(blocks) do
    {sections, path, current} =
      Enum.reduce(blocks, {[], [], []}, fn
        %{type: :heading, level: level, text: text}, {sections, path, current} ->
          {close(sections, path, current), heading(path, level, text), []}

        block, {sections, path, current} ->
          {sections, path, [block | current]}
      end)

    sections |> close(path, current) |> Enum.reverse()
  end

  defp close(sections, _path, []), do: sections

  defp close(sections, path, current),
    do: [{Enum.map(path, &elem(&1, 1)), Enum.reverse(current)} | sections]

  defp heading(path, level, text),
    do: Enum.take_while(path, &(elem(&1, 0) < level)) ++ [{level, text}]

  defp section(blocks, settings) do
    blocks
    |> Enum.flat_map(&units(&1, settings))
    |> pack(settings)
  end

  # The atoms a piece is packed from: `{kind, text, joiner}`, where `joiner` goes before it when
  # it follows another unit of its piece. A table's carry its header too.
  defp units(%{type: :paragraph, text: text}, settings) do
    case Tokens.estimate(text) <= settings.target do
      true -> [{:text, text, "\n\n"}]
      false -> text |> sentences() |> sentence_units(settings)
    end
  end

  defp units(%{type: :list, items: items}, settings) do
    items
    |> Enum.flat_map(&cut_words("- " <> &1, settings.max))
    |> Enum.with_index()
    |> Enum.map(fn {item, index} -> {:text, item, if(index == 0, do: "\n\n", else: "\n")} end)
  end

  defp units(%{type: :table, header: header, rows: rows}, settings) do
    head = if header, do: row(header), else: nil
    room = settings.max - Tokens.estimate(head || "")

    Enum.flat_map(rows, fn cells ->
      for part <- cut_words(row(cells), max(room, 16)), do: {{:table, head}, part, "\n"}
    end)
  end

  defp units(%{type: :code, text: text}, settings) do
    text
    |> String.split(~r/\R/u)
    |> Enum.flat_map(&cut_chars(&1, settings.max))
    |> Enum.map(&{:code, &1, "\n"})
  end

  defp row(cells), do: Enum.join(cells, " | ")

  defp sentences(text), do: String.split(text, ~r/(?<=[.!?؟。])\s+/u, trim: true)

  defp sentence_units(sentences, settings) do
    sentences
    |> Enum.flat_map(&cut_words(&1, settings.max))
    |> Enum.with_index()
    |> Enum.map(fn {sentence, index} ->
      {:text, sentence, if(index == 0, do: "\n\n", else: " ")}
    end)
  end

  @doc """
  `text` cut at its words into parts of at most `limit` tokens; `text` itself when it fits.
  """
  @spec cut_words(String.t(), pos_integer()) :: [String.t()]
  def cut_words(text, limit) do
    case Tokens.estimate(text) <= limit do
      true -> [text]
      false -> text |> Tokens.words() |> Enum.flat_map(&cut_chars(&1, limit)) |> group(limit)
    end
  end

  # Greedy groups of words, each at most `limit` tokens, counted as they are added.
  defp group(words, limit) do
    {groups, current, _words, _chars} =
      Enum.reduce(words, {[], [], 0, 0}, fn word, {groups, current, count, chars} ->
        added = {count + 1, chars + String.length(word) + if(current == [], do: 0, else: 1)}

        case current != [] and estimate(added) > limit do
          true -> {[join(current) | groups], [word], 1, String.length(word)}
          false -> {groups, [word | current], elem(added, 0), elem(added, 1)}
        end
      end)

    Enum.reverse([join(current) | groups])
  end

  defp estimate({words, chars}), do: max(ceil(words * 1.3), ceil(chars / 4))
  defp join(words), do: words |> Enum.reverse() |> Enum.join(" ")

  defp cut_chars(text, limit) do
    case String.length(text) > limit * 4 do
      true -> text |> String.graphemes() |> Enum.chunk_every(limit * 4) |> Enum.map(&Enum.join/1)
      false -> [text]
    end
  end

  # Packs units into pieces of at most `target` tokens; a piece is never mixed across kinds.
  defp pack(units, settings) do
    {pieces, current} =
      Enum.reduce(units, {[], nil}, fn {kind, text, joiner}, {pieces, current} ->
        add(current, kind, text, joiner, pieces, settings)
      end)

    Enum.reverse(flush(current, pieces))
  end

  defp add(nil, kind, text, _joiner, pieces, settings),
    do: {pieces, start(kind, text, nil, settings)}

  defp add(%{kind: kind} = current, kind, text, joiner, pieces, settings) do
    joined = current.text <> joiner <> text

    case Tokens.estimate(joined) <= settings.target do
      true -> {pieces, %{current | text: joined}}
      false -> {flush(current, pieces), start(kind, text, current, settings)}
    end
  end

  defp add(current, kind, text, _joiner, pieces, settings),
    do: {flush(current, pieces), start(kind, text, nil, settings)}

  defp start({:table, head} = kind, text, _before, _settings) when is_binary(head),
    do: %{kind: kind, text: head <> "\n" <> text, overlap: 0}

  defp start(:text, text, %{kind: :text} = before, settings) do
    carried =
      before.text
      |> Tokens.words()
      |> Enum.take(-Tokens.words_for(settings.overlap))
      |> Enum.join(" ")

    joined = carried <> " " <> text

    case carried != "" and Tokens.estimate(joined) <= settings.max do
      true -> %{kind: :text, text: joined, overlap: String.length(carried) + 1}
      false -> %{kind: :text, text: text, overlap: 0}
    end
  end

  defp start(kind, text, _before, _settings), do: %{kind: kind, text: text, overlap: 0}

  defp flush(nil, pieces), do: pieces
  defp flush(current, pieces), do: [%{text: current.text, overlap: current.overlap} | pieces]
end
