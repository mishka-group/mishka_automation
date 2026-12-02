# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.OnlyWhen do
  @moduledoc """
  The "Only when" of a CMS event trigger (#56): one condition on the data of the event, written as
  a person says it, `language is "en"` or `status is not "draft"`, with a dotted path for a value
  inside another (`author.role is "editor"`). Empty means always.

  It is read into one rule of the condition step (`MishkaAutomation.StepTypes.Condition`) and
  checked by it, so the comparison is the one the builder's "Choose a path" makes, and nothing is
  ever evaluated as code.
  """

  alias MishkaAutomation.StepTypes.Condition

  @rule ~r/^([a-z0-9_]+(?:\.[a-z0-9_]+)*)\s+is(\s+not)?\s+"([^"]*)"$/

  @typedoc "A condition read from its text, or `nil` for always."
  @type rule :: %{path: String.t(), op: String.t(), value: String.t()} | nil

  @doc "Reads the condition's text: `{:ok, nil}` for an empty one, `:error` for one it cannot read."
  @spec parse(String.t() | nil) :: {:ok, rule()} | :error
  def parse(nil), do: {:ok, nil}

  def parse(text) when is_binary(text) do
    case String.trim(text) do
      "" -> {:ok, nil}
      line -> line |> then(&Regex.run(@rule, &1)) |> rule()
    end
  end

  def parse(_text), do: :error

  defp rule([_all, path, "", value]), do: {:ok, %{path: path, op: "eq", value: value}}
  defp rule([_all, path, _not, value]), do: {:ok, %{path: path, op: "neq", value: value}}
  defp rule(_no_match), do: :error

  @doc "Whether the condition's text holds for `data`; an empty one always holds."
  @spec holds?(String.t() | nil, map()) :: boolean()
  def holds?(text, data) do
    case parse(text) do
      {:ok, nil} ->
        true

      {:ok, rule} ->
        settings = %{match: "all", rules: [rule]}

        {:ok, %{output: %{"holds" => holds}}} =
          Condition.run(%{settings: settings, input: data}, %{})

        holds

      :error ->
        false
    end
  end
end
