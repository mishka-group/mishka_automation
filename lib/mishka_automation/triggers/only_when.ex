# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.OnlyWhen do
  @moduledoc """
  The "Only when" of a CMS event trigger (#56): a condition on the data of the event, written as
  a person says it, `language is "en"`, `status is not "draft"` or `title contains "sale"`, with a
  dotted path for a value inside another (`author.role is "editor"`). `contains` tells capital
  letters from small ones, and in a list looks for one of its values. Several joined with `and`
  hold together: `status is not "verified" and source is "agent"`. Empty means always.

  It is read into rules of the condition step (`MishkaAutomation.StepType.Condition`) and
  checked by it, so the comparison is the one the builder's "Choose a path" makes, and nothing is
  ever evaluated as code.
  """

  alias MishkaAutomation.StepType.Condition

  @rule ~r/^([a-z0-9_]+(?:\.[a-z0-9_]+)*)\s+(is|is\s+not|contains)\s+"([^"]*)"$/

  # An "and" between two conditions, never one inside a quoted value.
  @joined ~r/(?<=")\s+and\s+(?=[a-z0-9_.]+\s+(?:is|contains)\s)/

  @typedoc "One condition read from its text."
  @type rule :: %{path: String.t(), op: String.t(), value: String.t()}

  @doc """
  Reads the text into its conditions, `[]` for an empty one (always), `:error` for one it cannot
  read.

      iex> MishkaAutomation.Triggers.OnlyWhen.parse(~s(language is "en" and status is not "draft"))
      {:ok, [%{path: "language", op: "eq", value: "en"}, %{path: "status", op: "neq", value: "draft"}]}
      iex> MishkaAutomation.Triggers.OnlyWhen.parse(~s(name is "salt and pepper"))
      {:ok, [%{path: "name", op: "eq", value: "salt and pepper"}]}
      iex> MishkaAutomation.Triggers.OnlyWhen.parse(~s(title contains "sale"))
      {:ok, [%{path: "title", op: "contains", value: "sale"}]}
      iex> MishkaAutomation.Triggers.OnlyWhen.parse("language = en")
      :error
  """
  @spec parse(String.t() | nil) :: {:ok, [rule()]} | :error
  def parse(nil), do: {:ok, []}

  def parse(text) when is_binary(text) do
    case String.trim(text) do
      "" -> {:ok, []}
      line -> @joined |> Regex.split(line) |> Enum.map(&rule(Regex.run(@rule, &1))) |> all()
    end
  end

  def parse(_text), do: :error

  # Every text contains nothing at all, so an empty one says no condition.
  defp rule([_all, _path, "contains", ""]), do: :error
  defp rule([_all, path, "contains", value]), do: %{path: path, op: "contains", value: value}
  defp rule([_all, path, "is", value]), do: %{path: path, op: "eq", value: value}
  defp rule([_all, path, _is_not, value]), do: %{path: path, op: "neq", value: value}
  defp rule(_no_match), do: :error

  defp all(rules), do: if(:error in rules, do: :error, else: {:ok, rules})

  @doc """
  The text with the first name of each condition's path read where `moved` says it is now, as
  it is when no path moved or it cannot be read.

      iex> MishkaAutomation.Triggers.OnlyWhen.moved(~s(title is "a" and slug is not "b"), %{"title" => "post.title"})
      ~s(post.title is "a" and slug is not "b")
  """
  @spec moved(String.t() | nil, %{optional(String.t()) => String.t()}) :: String.t() | nil
  def moved(text, moved) do
    case parse(text) do
      {:ok, [_one | _more]} ->
        @joined
        |> Regex.split(String.trim(text), include_captures: true)
        |> Enum.map_join(&Regex.replace(~r/^[a-z0-9_]+/, &1, fn name -> moved[name] || name end))

      _none ->
        text
    end
  end

  @doc "Whether every condition of the text holds for `data`; an empty one always holds."
  @spec holds?(String.t() | nil, map()) :: boolean()
  def holds?(text, data) do
    case parse(text) do
      {:ok, []} ->
        true

      {:ok, rules} ->
        settings = %{match: "all", rules: rules}

        {:ok, %{output: %{"holds" => holds}}} =
          Condition.run(%{settings: settings, input: data}, %{})

        holds

      :error ->
        false
    end
  end
end
