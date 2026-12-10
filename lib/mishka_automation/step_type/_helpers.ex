# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Helpers do
  @moduledoc """
  Small pure functions the core step types share: filling a setting's `{{path}}` placeholders from
  the run's data a step is given (`input`, `steps`, `trigger`), read as a condition's rules read
  them (`MishkaAutomation.StepType.Condition.read/2`), as a value (`filled/2`), a text
  (`written/2`) or a body that may be JSON (`written_body/2`), and checking a setting that holds
  them before any run fills it (`masked/2`).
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

  @doc """
  `text` with each `{{path}}` replaced by `mask`: how a setting holding placeholders is checked
  when it is saved, before a run fills it.

      iex> MishkaAutomation.StepType.Helpers.masked("https://x.com/orders/{{ input.id }}", "x")
      "https://x.com/orders/x"
  """
  @spec masked(String.t(), String.t()) :: String.t()
  def masked(text, mask) when is_binary(text),
    do: Regex.replace(@placeholder, text, fn _ -> mask end)

  @doc """
  A request body with each `{{path}}` filled from the run's `given` data. A body that is a JSON
  object or list once its placeholders are masked is filled as JSON, so no value can break it:
  inside a JSON string a value is written escaped (a quote or a line break in it stays text), and
  outside one it is written as JSON (a text quoted, a number, a list or a map as it is, a path
  the run does not have as `null`). Any other body is filled as `written/2` fills a text.

      iex> MishkaAutomation.StepType.Helpers.written_body(~s({"note": "{{input.note}}", "n": {{input.n}}}), %{"input" => %{"note" => ~s(say "hi"), "n" => 2}})
      ~s({"note": "say \\\\"hi\\\\"", "n": 2})
      iex> MishkaAutomation.StepType.Helpers.written_body("id={{input.n}}", %{"input" => %{"n" => 2}})
      "id=2"
  """
  @spec written_body(String.t() | nil, map()) :: String.t() | nil
  def written_body(nil, _given), do: nil

  def written_body(text, given) when is_binary(text) do
    case JSON.decode(masked(text, "null")) do
      {:ok, json} when is_map(json) or is_list(json) -> json_written(text, given)
      _not_json -> written(text, given)
    end
  end

  # Walks the body's text between placeholders, keeping whether it is inside a JSON string (and
  # whether the last character there was a backslash), and fills each placeholder by where it is.
  defp json_written(text, given) do
    {parts, _at} =
      @placeholder
      |> Regex.split(text, include_captures: true)
      |> Enum.reduce({[], {false, false}}, fn part, {parts, at} ->
        case Regex.run(@placeholder, part) do
          [^part, path] -> {[json_value(Condition.read(given, path), at) | parts], at}
          _text -> {[part | parts], scan(part, at)}
        end
      end)

    parts |> Enum.reverse() |> IO.iodata_to_binary()
  end

  defp scan(<<>>, at), do: at
  defp scan(<<_char, rest::binary>>, {true, true}), do: scan(rest, {true, false})
  defp scan(<<?\\, rest::binary>>, {true, false}), do: scan(rest, {true, true})
  defp scan(<<?", rest::binary>>, {inside, false}), do: scan(rest, {not inside, false})
  defp scan(<<_char, rest::binary>>, at), do: scan(rest, at)

  defp json_value(value, {true, _escaped}) do
    quoted = value |> text() |> JSON.encode!()
    binary_part(quoted, 1, byte_size(quoted) - 2)
  end

  defp json_value(value, {false, _escaped}), do: JSON.encode!(value)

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
