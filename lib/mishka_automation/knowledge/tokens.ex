# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Tokens do
  @moduledoc """
  How many tokens a text is, estimated from its words and characters (`docs/knowledge.md`,
  "Chunking"): every embedding model takes far more than a piece's 512, and an exact tokenizer
  per model would be a dependency for no gain. The larger of 1.3 tokens a word and one token per
  four characters, so a text of long words or of a script with no spaces is not undercounted.
  """

  @doc """
  The estimated tokens of `text`.

      iex> MishkaAutomation.Knowledge.Tokens.estimate("")
      0
      iex> MishkaAutomation.Knowledge.Tokens.estimate("Refunds take fourteen days.")
      7
  """
  @spec estimate(String.t()) :: non_neg_integer()
  def estimate(""), do: 0

  def estimate(text) do
    words = text |> String.split() |> length()
    max(ceil(words * 1.3), ceil(String.length(text) / 4))
  end

  @doc "The words of `text`, in order, split on any space."
  @spec words(String.t()) :: [String.t()]
  def words(text), do: String.split(text)

  @doc """
  How many of the last `words` make about `tokens` tokens: the overlap a piece carries from the
  one before it.

      iex> MishkaAutomation.Knowledge.Tokens.words_for(30)
      23
  """
  @spec words_for(non_neg_integer()) :: non_neg_integer()
  def words_for(tokens), do: floor(tokens / 1.3)
end
