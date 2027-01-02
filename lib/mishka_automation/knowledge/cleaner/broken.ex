# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Cleaner.Broken do
  @moduledoc """
  The core cleaner `broken`, which runs first: it mends a text that came broken and leaves out what holds no word.

    * **Wrong letters**: UTF-8 that was read as Windows-1252 on its way ("â€™" is "’", "Ã©" is "é") is read again; letters
      nobody sees (a zero-width space, a soft hyphen, a control character, `U+FFFD`) go.
    * **Lines cut in two**: of a file with lines (a PDF, a plain text) a paragraph that stops inside a sentence and the one
      that goes on are one, a hyphen at the cut taken out.
    * **Nothing in it**: a paragraph or a list item with no letter and no digit.
    * **Said twice**: a block that is the same as the one before it, and a paragraph that only says its heading again.

  Code and tables are never changed.
  """
  use MishkaAutomation.Knowledge.Cleaner,
    key: "broken",
    label: "Broken text",
    summary: "Mends wrong letters and cut lines, and leaves out empty and repeated ones."

  use Gettext, backend: MishkaCmsCore.Gettext

  @lined ["application/pdf", "text/plain"]
  @unseen ~r/[\x{0000}-\x{0008}\x{000B}\x{000C}\x{000E}-\x{001F}\x{007F}\x{00AD}\x{200B}\x{2060}\x{FEFF}\x{FFFD}]/u
  @word ~r/[\p{L}\p{N}]/u
  # Two or more letters in a row that each stand for one byte of Windows-1252 above 127.
  @run ~r/[\x{0080}-\x{00FF}€‚ƒ„…†‡ˆ‰Š‹ŒŽ‘’“”•–—˜™š›œžŸ]{2,}/u
  @letters %{
    ?€ => 0x80,
    ?‚ => 0x82,
    ?ƒ => 0x83,
    ?„ => 0x84,
    ?… => 0x85,
    ?† => 0x86,
    ?‡ => 0x87,
    ?ˆ => 0x88,
    ?‰ => 0x89,
    ?Š => 0x8A,
    ?‹ => 0x8B,
    ?Œ => 0x8C,
    ?Ž => 0x8E,
    ?‘ => 0x91,
    ?’ => 0x92,
    ?“ => 0x93,
    ?” => 0x94,
    ?• => 0x95,
    ?– => 0x96,
    ?— => 0x97,
    ?˜ => 0x98,
    ?™ => 0x99,
    ?š => 0x9A,
    ?› => 0x9B,
    ?œ => 0x9C,
    ?ž => 0x9E,
    ?Ÿ => 0x9F
  }
  # A cut line is a long one that ends inside a sentence.
  @cut_after 40

  @impl true
  def clean(blocks, context) do
    {kept, dropped} =
      blocks
      |> Enum.map(&mended/1)
      |> joined(context[:media_type] in @lined)
      |> Enum.reduce({[], []}, &sorted/2)

    {:ok, Enum.reverse(kept), Enum.reverse(dropped)}
  end

  defp mended(%{type: type} = block) when type in [:code, :table], do: block

  defp mended(%{type: :list, items: items} = block),
    do: %{block | items: Enum.map(items, &letters/1)}

  defp mended(%{text: text} = block), do: %{block | text: letters(text)}

  # Read again until nothing changes: a text may have been through it twice.
  defp letters(text) do
    case @run |> Regex.replace(text, &reread/1) |> String.replace(@unseen, "") |> String.trim() do
      ^text -> text
      mended -> letters(mended)
    end
  end

  defp reread(run) do
    bytes = for <<letter::utf8 <- run>>, into: <<>>, do: <<Map.get(@letters, letter, letter)>>
    if String.valid?(bytes), do: bytes, else: run
  end

  defp joined(blocks, false), do: blocks

  defp joined(blocks, true), do: blocks |> Enum.reduce([], &beside/2) |> Enum.reverse()

  defp beside(block, [before | rest] = done),
    do: if(cut?(before, block), do: [one(before, block) | rest], else: [block | done])

  defp beside(block, []), do: [block]

  defp cut?(%{type: :paragraph, text: before}, %{type: :paragraph, text: text}),
    do:
      String.length(before) > @cut_after and Regex.match?(~r/[\p{Ll},-]\z/u, before) and
        Regex.match?(~r/\A\p{Ll}/u, text)

  defp cut?(_before, _block), do: false

  defp one(%{text: before} = block, %{text: text}) do
    case Regex.match?(~r/\p{L}-\z/u, before) do
      true -> %{block | text: String.slice(before, 0..-2//1) <> text}
      false -> %{block | text: before <> " " <> text}
    end
  end

  defp sorted(%{type: :list, items: items} = list, {kept, dropped}) do
    case items |> Enum.filter(&Regex.match?(@word, &1)) |> Enum.dedup() do
      [] -> {kept, [left(list, :empty) | dropped]}
      items -> repeated(%{list | items: items}, {kept, dropped})
    end
  end

  defp sorted(%{type: :paragraph, text: text} = block, {kept, dropped} = sorted) do
    case {Regex.match?(@word, text), kept} do
      {false, _kept} -> {kept, [left(block, :empty) | dropped]}
      {true, [%{type: :heading, text: ^text} | _rest]} -> {kept, [left(block, :twice) | dropped]}
      {true, _kept} -> repeated(block, sorted)
    end
  end

  defp sorted(block, sorted), do: repeated(block, sorted)

  defp repeated(block, {[block | _rest] = kept, dropped}),
    do: {kept, [left(block, :twice) | dropped]}

  defp repeated(block, {kept, dropped}), do: {[block | kept], dropped}

  defp left(block, :empty), do: %{block: block, why: gettext_noop("No words in it")}
  defp left(block, :twice), do: %{block: block, why: gettext_noop("Said twice")}
end
