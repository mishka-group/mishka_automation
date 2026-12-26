# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Marks do
  @moduledoc """
  The five marks of a message's text (`MishkaAutomation.Channels.Message`) read once for every
  platform: `**bold**`, `_italic_`, `` `code` ``, `[words](https://…)`, and a line that starts with
  `- `, which stays as it is written.

      iex> MishkaAutomation.Channels.Marks.read("**New** at [the shop](https://a.test)")
      [{:bold, "New"}, {:plain, " at "}, {:link, "the shop", "https://a.test"}]

  A mark that is not closed on its line is plain text, and so is a `_` inside a word, so a name
  like `order_id` is never bent. A platform cuts what `read/1` answers with `parts/3`, writes each
  mark its own way and escapes every text itself.
  """

  @type mark ::
          {:plain | :bold | :italic | :code, String.t()}
          | {:link, String.t(), String.t()}

  @doc "The text as its marks, in order. No text is lost."
  @spec read(String.t()) :: [mark()]
  def read(text), do: scan(text, "", [])

  defp scan("", plain, marks), do: plain |> keep(marks) |> Enum.reverse()

  defp scan("**" <> rest = text, plain, marks) do
    case enclosed(rest, "**") do
      {inner, left} -> scan(left, "", [{:bold, inner} | keep(plain, marks)])
      :none -> on(text, plain, marks)
    end
  end

  defp scan("`" <> rest = text, plain, marks) do
    case enclosed(rest, "`") do
      {inner, left} -> scan(left, "", [{:code, inner} | keep(plain, marks)])
      :none -> on(text, plain, marks)
    end
  end

  defp scan("_" <> rest = text, plain, marks) do
    with false <- word_end?(plain),
         {inner, left} <- enclosed(rest, "_"),
         false <- word_start?(left) do
      scan(left, "", [{:italic, inner} | keep(plain, marks)])
    else
      _inside_a_word -> on(text, plain, marks)
    end
  end

  defp scan("[" <> rest = text, plain, marks) do
    with {words, left} <- enclosed(rest, "]("),
         {"https://" <> host = url, left} when host != "" <- enclosed(left, ")"),
         false <- String.contains?(url, [" ", "\t"]) do
      scan(left, "", [{:link, words, url} | keep(plain, marks)])
    else
      _no_link -> on(text, plain, marks)
    end
  end

  defp scan(text, plain, marks), do: on(text, plain, marks)

  defp on(<<next::utf8, rest::binary>>, plain, marks),
    do: scan(rest, <<plain::binary, next::utf8>>, marks)

  defp keep("", marks), do: marks
  defp keep(plain, marks), do: [{:plain, plain} | marks]

  # What stands before `close` on the same line, with no space at either end.
  defp enclosed(text, close) do
    with [inner, left] when inner != "" <- String.split(text, close, parts: 2),
         false <- String.contains?(inner, "\n"),
         ^inner <- String.trim(inner) do
      {inner, left}
    else
      _not_closed -> :none
    end
  end

  defp word_end?(text), do: text |> String.last() |> word?()
  defp word_start?(text), do: text |> String.first() |> word?()

  defp word?(nil), do: false
  defp word?("_"), do: true
  defp word?(char), do: String.upcase(char) != String.downcase(char) or char in digits()

  defp digits, do: ~w(0 1 2 3 4 5 6 7 8 9)

  @doc """
  The marks of `text` in parts of at most `limit`, as `size` measures a text: a platform counts
  letters or its own units. `beside` is what a mark writes beside its words, for a platform whose limit
  counts the signs and the address of a link too; it has to be less than `limit`. A part ends at a line or a word where it can, and a mark that is cut
  goes on in the next part as the same mark.
  """
  @spec parts(
          String.t(),
          pos_integer(),
          (String.t() -> non_neg_integer()),
          (mark() -> non_neg_integer())
        ) :: [[mark()]]
  def parts(text, limit, size \\ &String.length/1, beside \\ fn _mark -> 0 end),
    do: text |> read() |> fill([], 0, [], %{limit: limit, size: size, beside: beside})

  defp fill([], [], _used, parts, _by), do: Enum.reverse(parts)
  defp fill([], part, _used, parts, _by), do: Enum.reverse([Enum.reverse(part) | parts])

  defp fill([mark | rest] = marks, part, used, parts, %{limit: limit} = by) do
    beside = by.beside.(mark)
    length = by.size.(words(mark)) + beside

    cond do
      used + length <= limit ->
        fill(rest, [mark | part], used + length, parts, by)

      used > 0 and length <= limit and elem(mark, 0) != :plain ->
        fill(marks, [], 0, [Enum.reverse(part) | parts], by)

      true ->
        {fits, left} = cut(words(mark), limit - used - beside, by.size, used == 0)
        part = if fits == "", do: part, else: [with_words(mark, fits) | part]
        rest = if left == "", do: rest, else: [with_words(mark, left) | rest]
        fill(rest, [], 0, [Enum.reverse(part) | parts], by)
    end
  end

  defp words({_kind, text}), do: text
  defp words({:link, words, _url}), do: words

  defp with_words({:link, _words, url}, text), do: {:link, text, url}
  defp with_words({kind, _words}, text), do: {kind, text}

  # `alone?` is a part with nothing else in it: a word longer than a part is cut anywhere.
  defp cut(text, room, size, alone?) do
    {fits, left} = text |> String.graphemes() |> take(room, size, [])

    case {left, last_break(fits)} do
      {[], _break} ->
        {Enum.join(fits), ""}

      {_more, nil} when alone? ->
        {Enum.join(fits), Enum.join(left)}

      {_more, nil} ->
        {"", text}

      {_more, at} ->
        {kept, moved} = Enum.split(fits, at)
        {Enum.join(kept), (moved ++ left) |> Enum.join() |> String.trim_leading()}
    end
  end

  defp take([next | rest] = letters, room, size, taken) do
    case room - size.(next) do
      left when left >= 0 -> take(rest, left, size, [next | taken])
      _full -> {Enum.reverse(taken), letters}
    end
  end

  defp take([], _room, _size, taken), do: {Enum.reverse(taken), []}

  # The last line's end in the second half, else the last space.
  defp last_break(letters) do
    count = length(letters)
    found = letters |> Enum.with_index() |> Enum.filter(&(elem(&1, 0) in ["\n", " "]))
    line = found |> Enum.filter(&match?({"\n", at} when at * 2 >= count, &1)) |> List.last()

    case line || List.last(found) do
      {_break, at} when at > 0 -> at
      _none -> nil
    end
  end
end
