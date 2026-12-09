# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Helpers do
  @moduledoc """
  Small pure functions the core step types share: filling a setting's `{{path}}` placeholders from
  the run's data a step is given (`input`, `steps`, `trigger`), read as a condition's rules read
  them (`MishkaAutomation.StepType.Condition.read/2`).
  """

  alias MishkaAutomation.StepType.Condition

  @placeholder ~r/\{\{\s*([A-Za-z0-9_.\-]+)\s*\}\}/

  @doc """
  `data` with each `{{path}}` filled from the run's `given` data: a value that is only a
  placeholder takes the value as it is, one inside a text is written in, and a path the run does
  not have is empty.

      iex> MishkaAutomation.StepType.Helpers.filled(%{"n" => "{{input.n}}", "t" => "n={{input.n}}"}, %{"input" => %{"n" => 3}})
      %{"n" => 3, "t" => "n=3"}
  """
  @spec filled(map() | nil, map()) :: map()
  def filled(nil, _given), do: %{}

  def filled(data, given) when is_map(data),
    do: Map.new(data, fn {name, value} -> {to_string(name), fill(value, given)} end)

  @doc """
  `text` with each `{{path}}` written in from the run's `given` data, always a text: a value that
  is not one is written as JSON, and a path the run does not have is empty.

      iex> MishkaAutomation.StepType.Helpers.written("Order {{input.id}}: {{input.tags}}", %{"input" => %{"id" => 7, "tags" => ["a"]}})
      ~s(Order 7: ["a"])
      iex> MishkaAutomation.StepType.Helpers.written("{{input.none}}", %{})
      ""
  """
  @spec written(String.t() | nil, map()) :: String.t()
  def written(nil, _given), do: ""

  def written(text, given) when is_binary(text),
    do:
      Regex.replace(@placeholder, text, fn _whole, path -> text(Condition.read(given, path)) end)

  defp fill(value, given) when is_binary(value) do
    case Regex.run(@placeholder, value) do
      [^value, path] -> Condition.read(given, path)
      _text -> written(value, given)
    end
  end

  defp fill(value, _given), do: value

  defp text(nil), do: ""
  defp text(value) when is_binary(value), do: value

  defp text(value) when is_number(value) or is_boolean(value) or is_atom(value),
    do: to_string(value)

  defp text(value), do: JSON.encode!(value)
end
