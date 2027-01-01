# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Fitting do
  @moduledoc """
  Which of a list the words of an agent fit, best first: the step types of
  `MishkaAutomation.Builder.StepSearch`, the pictures of `MishkaAutomation.Builder.Pictures` and the
  components of `MishkaAutomation.Builder.PageComponents`.

  A word counts for more the fewer items it fits, so "blog" weighs more than "new", and twice in an
  item's own key. It fits a text that holds it as a word or the start of one ("post", "posts").
  """

  @doc """
  The words of `text` worth looking for: those of more than two letters, each once.

      iex> MishkaAutomation.Builder.Fitting.words("A red mug, a RED cup")
      ["red", "mug", "cup"]
  """
  @spec words(String.t() | nil) :: [String.t()]
  def words(nil), do: []
  def words(text), do: text |> tokens() |> Enum.filter(&(String.length(&1) > 2))

  @doc "Every word of `text` in small letters, each once."
  @spec tokens(String.t()) :: [String.t()]
  def tokens(text),
    do: ~r/[^\p{L}\p{N}]+/u |> Regex.split(String.downcase(text), trim: true) |> Enum.uniq()

  @doc """
  The word without the ending a list may not have.

      iex> Enum.map(["mugs", "painted", "bus"], &MishkaAutomation.Builder.Fitting.stem/1)
      ["mugs", "paint", "bus"]
  """
  @spec stem(String.t()) :: String.t()
  def stem(word) do
    case String.replace(word, ~r/(ing|es|ed|s)$/u, "") do
      stem when byte_size(stem) > 3 -> stem
      _short -> word
    end
  end

  @doc """
  The `items` that `words` (`words/1`) fit, best first, or all of them in their order with no words.
  `text` answers the key of an item and its other words.
  """
  @spec best([item], [String.t()], (item -> {String.t(), String.t()})) :: [item] when item: term()
  def best(items, [], _text), do: items

  def best(items, words, text) do
    stems = Enum.map(words, &stem/1)

    held =
      for item <- items,
          {key, words} = text.(item),
          key = held(key, stems),
          words = held(words, stems),
          key != [] or words != [],
          do: {item, key, Enum.uniq(key ++ words)}

    seen = held |> Enum.flat_map(&elem(&1, 2)) |> Enum.frequencies()
    weight = fn stem -> :math.log(1 + length(items) / Map.fetch!(seen, stem)) end

    held
    |> Enum.sort_by(fn {_item, key, all} -> Enum.sum_by(key ++ all, weight) end, :desc)
    |> Enum.map(&elem(&1, 0))
  end

  defp held(text, stems) do
    held = tokens(text)
    Enum.filter(stems, fn stem -> Enum.any?(held, &String.starts_with?(&1, stem)) end)
  end
end
