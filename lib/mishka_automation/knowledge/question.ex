# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Question do
  @moduledoc """
  A question as search reads it (`docs/knowledge.md`, "Search"): its words joined by OR, since a
  question like "how do we serve many sites from one install" matches nothing when every word
  must be there, and each quoted phrase kept as a phrase. A word is a run of letters and digits in
  any script; everything else, the full text operators among it, is a space, so no question can
  break the query.

  `tsquery` is the text handed to `to_tsquery(config, ?)` (Postgrex has no `tsquery` type): the
  config stems each word and drops its stop words, so a question of only stop words matches
  nothing. A question with no word has no `tsquery`, and search answers no hit without asking the
  database.
  """

  @max_terms 32

  @enforce_keys [:text, :terms, :phrases, :tsquery]
  defstruct [:text, :terms, :phrases, :tsquery]

  @typedoc "A question read: its words outside quotes, its phrases, and its query text."
  @type t :: %__MODULE__{
          text: String.t(),
          terms: [String.t()],
          phrases: [[String.t()]],
          tsquery: String.t() | nil
        }

  @doc """
  Reads `text` into its terms, phrases and query text.

      iex> MishkaAutomation.Knowledge.Question.new("How long does a refund take?").tsquery
      "how | long | does | a | refund | take"

      iex> MishkaAutomation.Knowledge.Question.new(~s(refund "fourteen days" & !x)).tsquery
      "(fourteen <-> days) | refund | x"

      iex> MishkaAutomation.Knowledge.Question.new("  ?! ").tsquery
      nil
  """
  @spec new(String.t() | nil) :: t()
  def new(text) do
    text = to_string(text)

    phrases =
      for [_all, phrase] <- Regex.scan(~r/"([^"]*)"/u, text),
          words = words(phrase),
          words != [],
          do: words

    terms = text |> String.replace(~r/"[^"]*"/u, " ") |> words() |> Enum.uniq()

    parts =
      Enum.map(phrases, &phrase/1) ++ terms

    %__MODULE__{
      text: text,
      terms: terms,
      phrases: phrases,
      tsquery: query(Enum.take(parts, @max_terms))
    }
  end

  defp words(text), do: ~r/[\p{L}\p{N}]+/u |> Regex.scan(String.downcase(text)) |> List.flatten()

  defp phrase([word]), do: word
  defp phrase(words), do: "(" <> Enum.join(words, " <-> ") <> ")"

  defp query([]), do: nil
  defp query(parts), do: Enum.join(parts, " | ")
end
