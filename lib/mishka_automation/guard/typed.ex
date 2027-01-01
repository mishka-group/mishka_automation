# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Typed do
  @moduledoc """
  A typed answer (#387, ADR 0100): a value that can be only what its step said before it read
  anything. It is the one thing that carries no mark of words from outside on
  (`MishkaAutomation.Guard.Words`), so what counts as one is decided here, by the engine, from the
  value itself.

  A kind is data, as a step's settings hold it:

  | Kind | The value |
  |---|---|
  | `%{"label" => ["bug", "question"]}` | one of the list, letter for letter |
  | `%{"labels" => ["bug", "docs"]}` | a list of them, each once |
  | `%{"yes_no" => true}` | `true` or `false` |
  | `%{"number" => true}`, or `%{"number" => [min, max]}` | a number, between the two |
  | `%{"date" => true}` | a day or a moment as ISO 8601 writes it |
  | `%{"text" => 200}` | a text of so many letters: never typed, it keeps its mark |

  A list of labels that takes one of its words from the run (`{{path}}`) is no list of the site's own,
  so nothing out of it is a typed answer.
  """

  alias MishkaAutomation.StepType.Helpers

  @most_number 1.0e15
  @most_labels 200

  @type kind :: %{String.t() => term()}

  @doc """
  Whether `value` is a typed answer of `kind`.

      iex> MishkaAutomation.Guard.Typed.typed?("bug", %{"label" => ["bug", "question"]})
      true
      iex> MishkaAutomation.Guard.Typed.typed?("bug, and also this", %{"label" => ["bug", "question"]})
      false
      iex> MishkaAutomation.Guard.Typed.typed?(12, %{"number" => [0, 10]})
      false
      iex> MishkaAutomation.Guard.Typed.typed?("2027-01-01", %{"date" => true})
      true
      iex> MishkaAutomation.Guard.Typed.typed?("anything", %{"text" => 200})
      false
  """
  @spec typed?(term(), kind()) :: boolean()
  def typed?(value, %{"label" => [_one | _more] = labels}) when is_binary(value),
    do: value in labels and own?(labels)

  def typed?([_one | _more] = values, %{"labels" => [_label | _more_labels] = labels}),
    do:
      length(values) <= @most_labels and values == Enum.uniq(values) and values -- labels == [] and
        own?(labels)

  def typed?([], %{"labels" => _labels}), do: true
  def typed?(value, %{"yes_no" => true}), do: is_boolean(value)

  def typed?(value, %{"number" => [min, max]}) when is_number(min) and is_number(max),
    do: is_number(value) and value >= min and value <= max

  def typed?(value, %{"number" => true}), do: is_number(value) and abs(value) <= @most_number
  def typed?(value, %{"date" => true}) when is_binary(value), do: date?(value)
  def typed?(_value, _kind), do: false

  defp own?(labels), do: not Helpers.from_run?(labels)

  # ISO 8601 alone: a text with anything beside the date does not parse.
  defp date?(value) do
    match?({:ok, _day}, Date.from_iso8601(value)) or
      match?({:ok, _moment}, NaiveDateTime.from_iso8601(value))
  end

  @doc """
  The names of `output`'s fields that are typed answers by `kinds` (a kind for each name), sorted.

      iex> MishkaAutomation.Guard.Typed.fields(%{"kind" => "bug", "summary" => "It fails"}, %{"kind" => %{"label" => ["bug"]}, "summary" => %{"text" => 200}})
      ["kind"]
  """
  @spec fields(term(), %{String.t() => kind()}) :: [String.t()]
  def fields(output, kinds) when is_map(output) and is_map(kinds) do
    for {name, kind} <- Enum.sort(kinds),
        is_map_key(output, name),
        typed?(output[name], kind),
        do: name
  end

  def fields(_output, _kinds), do: []
end
