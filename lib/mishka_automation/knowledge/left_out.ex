# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.LeftOut do
  @moduledoc """
  What the cleaners took out of a captured text, as its note's version keeps it
  (`MishkaAutomation.KnowledgeNoteVersion`'s `left_out`), and how a person brings a block of it back. Each is a map with its
  `text` in Markdown, the reason in `why`, the cleaner's key in `by`, in `at` how many blocks of the text stand before its place,
  and `back` once a person brought it back: a source that reads the page again then keeps it too (`again/3`).
  """

  alias MishkaAutomation.Knowledge.{Capture, Cleaner, Parser}

  @most 300
  @most_bytes 100_000

  @doc """
  What `cleaned` left out (`MishkaAutomation.Knowledge.Cleaner.run/2`), as a version keeps it: at most #{@most} blocks and
  #{div(@most_bytes, 1000)} KB, the first ones of the text.

      iex> cleaned = %{left_out: [%{block: %{type: :paragraph, text: "Share"}, why: "Words of the page's frame", by: "frame_words", at: 3}]}
      iex> MishkaAutomation.Knowledge.LeftOut.of(cleaned)
      [%{"text" => "Share", "why" => "Words of the page's frame", "by" => "frame_words", "at" => 3}]
  """
  @spec of(%{:left_out => [Cleaner.left_out() | Cleaner.seeded()], optional(atom()) => term()}) ::
          [map()]
  def of(%{left_out: left_out}) do
    left_out
    |> Enum.sort_by(& &1.at)
    |> Enum.take(@most)
    |> Enum.map(&entry/1)
    |> Enum.reduce_while({[], 0}, fn %{"text" => text} = one, {kept, size} ->
      size = size + byte_size(text)
      if size > @most_bytes, do: {:halt, {kept, size}}, else: {:cont, {[one | kept], size}}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp entry(%{kept: one, at: at}), do: %{one | "at" => at}

  defp entry(one),
    do: %{
      "text" => Capture.markdown([one.block]),
      "why" => one.why,
      "by" => one.by,
      "at" => one.at
    }

  @doc """
  What a version left out before, for a text that is cleaned again (`MishkaAutomation.Knowledge.Cleaner.run/4`): each keeps its
  place in the text that is left. Without the ones a person brought back, which stand in the text.
  """
  @spec seed([map()] | nil) :: [Cleaner.seeded()]
  def seed(left_out),
    do:
      for(
        %{"at" => at} = one when not is_map_key(one, "back") <- left_out || [],
        do: %{kept: one, at: at}
      )

  @doc "`left_out` with what a person had brought back `before` still marked so, where it says nothing of it."
  @spec with_back([map()], [map()] | nil) :: [map()]
  def with_back(left_out, before) do
    said = for %{"back" => true, "text" => words} <- left_out, into: MapSet.new(), do: words

    left_out ++
      for %{"back" => true, "text" => words} = one <- before || [],
          not MapSet.member?(said, words),
          do: one
  end

  @doc """
  `text` with the block of `left_out` at `index` back in its place, and what is left out then; `:error` when there is none.

      iex> left_out = [%{"text" => "Share", "at" => 0}, %{"text" => "Next", "at" => 1}]
      iex> MishkaAutomation.Knowledge.LeftOut.back("A mug.", left_out, 0)
      {:ok, "Share\\n\\nA mug.", [%{"text" => "Share", "at" => 0, "back" => true}, %{"text" => "Next", "at" => 2}]}
  """
  @spec back(String.t(), [map()], integer()) :: {:ok, String.t(), [map()]} | :error
  def back(text, left_out, index) do
    case index >= 0 && Enum.at(left_out, index) do
      %{"at" => at, "text" => words} = one when not is_map_key(one, "back") ->
        own = blocks(words)
        {before, behind} = text |> blocks() |> Enum.split(at)

        others =
          left_out
          |> Enum.with_index(&moved(&1, {&1["at"], &2} > {at, index}, length(own)))
          |> List.replace_at(index, Map.put(one, "back", true))

        {:ok, Capture.markdown(before ++ own ++ behind), others}

      _none ->
        :error
    end
  end

  defp moved(other, true, by), do: Map.update!(other, "at", &(&1 + by))
  defp moved(other, false, _by), do: other

  @doc "`text` and its `left_out` with each block back that a person brought back in `before`, the version this one follows."
  @spec again(String.t(), [map()] | nil, [map()] | nil) :: {String.t(), [map()] | nil}
  def again(text, left_out, before) do
    wanted = for %{"back" => true, "text" => words} <- before || [], into: MapSet.new(), do: words

    for {%{"text" => words}, index} <- Enum.with_index(left_out || []),
        MapSet.member?(wanted, words),
        reduce: {text, left_out} do
      {text, left_out} ->
        {:ok, text, left_out} = back(text, left_out, index)
        {text, left_out}
    end
  end

  @doc "A reason in the reader's language: a cleaner writes it in English, and a note keeps it so."
  @spec why(String.t()) :: String.t()
  def why(why), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", why)

  defp blocks(text) do
    {:ok, %{blocks: blocks}} = Parser.parse(Parser.Markdown, text)
    blocks
  end
end
