# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Helpers do
  @moduledoc """
  Small pure functions the core step types share: filling a setting's `{{path}}` placeholders from
  the run's data a step is given (`input`, `steps`, `trigger`), read as a condition's rules read
  them (`MishkaAutomation.StepType.Condition.read/2`), as a value (`filled/2`), a text
  (`written/2`) or a body that may be JSON (`written_body/2`), checking a setting that holds
  them before any run fills it (`masked/2`), and naming them (`placeholders/1`).

  A placeholder is `{{`, a path of letters, digits, `_`, `.` and `-` with spaces allowed around
  it, and `}}`; the text is read once, byte by byte (`parts/1`), with no regular expression.
  """

  alias MishkaAutomation.StepType.Condition

  @spaces [?\s, ?\t, ?\n, ?\r, ?\f, ?\v]

  @typedoc "A piece of a text: plain text, or a placeholder with its path and its text as written."
  @type part :: {:text, String.t()} | {:path, String.t(), String.t()}

  @doc """
  `data` with each `{{path}}` filled from the run's `given` data, in the maps and lists inside it
  too, at any depth: a value that is only a placeholder takes the value as it is, one inside a text
  is written in, and a path the run does not have is empty. Names are never filled, and neither is
  a value that was filled in: a visitor's text that holds `{{…}}` stays that text.

      iex> MishkaAutomation.StepType.Helpers.filled(%{"n" => "{{input.n}}", "t" => "n={{input.n}}"}, %{"input" => %{"n" => 3}})
      %{"n" => 3, "t" => "n=3"}
      iex> MishkaAutomation.StepType.Helpers.filled(%{"lines" => [%{"id" => "{{input.n}}"}]}, %{"input" => %{"n" => 3}})
      %{"lines" => [%{"id" => 3}]}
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

  def written(text, given) when is_binary(text) do
    text
    |> parts()
    |> Enum.map(fn
      {:text, plain} -> plain
      {:path, path, _written} -> text(Condition.read(given, path))
    end)
    |> IO.iodata_to_binary()
  end

  @doc """
  Whether a record holds all of `where`, a field each. A field may be a path of its own
  (`"output.reason"`). Its value is one of:

    * `""` or nil: the field is empty, so nil, an empty text or list, and one the record does not
      have, all count;
    * `%{"op" => op}` with a `"value"` where the operator takes one: as a "Choose a path" rule
      compares (`MishkaAutomation.StepType.Condition.operators/0`);
    * any other value: the field has that value.

      iex> MishkaAutomation.StepType.Helpers.holds?(%{"title" => "One", "excerpt" => nil}, %{"excerpt" => ""})
      true
      iex> MishkaAutomation.StepType.Helpers.holds?(%{"views" => 12}, %{"views" => %{"op" => "gt", "value" => 10}})
      true
      iex> MishkaAutomation.StepType.Helpers.holds?(%{"lang" => "en"}, %{"lang" => "de"})
      false
  """
  @spec holds?(term(), map()) :: boolean()
  def holds?(record, where) when is_map(where),
    do: Enum.all?(where, fn {field, want} -> record |> field(field) |> wanted?(want) end)

  defp wanted?(value, empty) when empty in [nil, ""], do: Condition.holds?(value, "empty", nil)
  defp wanted?(value, %{"op" => op} = rule), do: Condition.holds?(value, op, rule["value"])
  defp wanted?(value, want), do: value == want

  @doc "The value of a record's `field`, or of the path it names; nil for one it does not have."
  @spec field(term(), term()) :: term()
  def field(record, key) when is_map(record) and is_map_key(record, key),
    do: Map.fetch!(record, key)

  def field(record, key) when is_map(record) and is_binary(key), do: Condition.read(record, key)
  def field(_record, _key), do: nil

  @doc """
  `text` with each `{{path}}` replaced by `mask`: how a setting holding placeholders is checked
  when it is saved, before a run fills it.

      iex> MishkaAutomation.StepType.Helpers.masked("https://x.com/orders/{{ input.id }}", "x")
      "https://x.com/orders/x"
  """
  @spec masked(String.t(), String.t()) :: String.t()
  def masked(text, mask) when is_binary(text) do
    text
    |> parts()
    |> Enum.map(fn
      {:text, plain} -> plain
      {:path, _path, _written} -> mask
    end)
    |> IO.iodata_to_binary()
  end

  @doc """
  The paths of `text`'s `{{path}}` placeholders, in the order they are written, each as many
  times as it is written; `[]` for anything but a text.

      iex> MishkaAutomation.StepType.Helpers.placeholders("{{ input.id }} and {{steps.a.output}} {{ no way }}")
      ["input.id", "steps.a.output"]
  """
  @spec placeholders(term()) :: [String.t()]
  def placeholders(text) when is_binary(text),
    do: for({:path, path, _written} <- parts(text), do: path)

  def placeholders(_value), do: []

  @doc """
  Whether `value` takes some of itself from the run: a placeholder in its text, or in a text it
  holds at any depth.

      iex> MishkaAutomation.StepType.Helpers.from_run?(%{"tags" => ["new", "{{input.tag}}"]})
      true
      iex> MishkaAutomation.StepType.Helpers.from_run?("published")
      false
  """
  @spec from_run?(term()) :: boolean()
  def from_run?(value), do: paths(value) != []

  @doc """
  The paths of every placeholder of `value`, in its text or in a text it holds at any depth.

      iex> MishkaAutomation.StepType.Helpers.paths(%{"id" => "{{input.id}}", "tags" => ["new", "{{steps.a.output}}"]})
      ["input.id", "steps.a.output"]
  """
  @spec paths(term()) :: [String.t()]
  def paths(value) when is_list(value), do: Enum.flat_map(value, &paths/1)

  def paths(value) when is_map(value) and not is_struct(value),
    do: value |> Map.values() |> paths()

  def paths(value), do: placeholders(value)

  @doc """
  `text` cut into its plain pieces and its placeholders, in order, read once byte by byte: at
  `{{` a placeholder is read (spaces, a path, spaces, `}}`); when it is not one, the `{` stays
  text and the reading goes on from the next byte.

      iex> MishkaAutomation.StepType.Helpers.parts("a {{{ input.x }}}")
      [{:text, "a {"}, {:path, "input.x", "{{ input.x }}"}, {:text, "}"}]
  """
  @spec parts(String.t()) :: [part()]
  def parts(text) when is_binary(text), do: text |> cut(0, 0, []) |> Enum.reverse()

  # `from` is where the plain piece being read began, `at` the byte being read.
  defp cut(text, from, at, parts) when at >= byte_size(text), do: plain(text, from, at, parts)

  defp cut(text, from, at, parts) do
    case text do
      <<_head::binary-size(^at), "{{", rest::binary>> ->
        case placeholder(rest) do
          {:ok, path, used} ->
            written = binary_part(text, at, used + 2)
            parts = [{:path, path, written} | plain(text, from, at, parts)]
            cut(text, at + used + 2, at + used + 2, parts)

          :error ->
            cut(text, from, at + 1, parts)
        end

      _other ->
        cut(text, from, at + 1, parts)
    end
  end

  defp plain(_text, from, from, parts), do: parts
  defp plain(text, from, at, parts), do: [{:text, binary_part(text, from, at - from)} | parts]

  # After `{{`: spaces, a path, spaces and `}}`; the path and the bytes read up to the end.
  defp placeholder(rest) do
    {_spaces, after_spaces} = take(rest, &(&1 in @spaces))
    {path, after_path} = take(after_spaces, &path_byte?/1)
    {_spaces, after_end} = take(after_path, &(&1 in @spaces))

    case {path, after_end} do
      {"", _rest} -> :error
      {path, "}}" <> left} -> {:ok, path, byte_size(rest) - byte_size(left)}
      _not_closed -> :error
    end
  end

  defp take(text, keep?), do: take(text, keep?, 0)

  defp take(text, keep?, n) do
    case text do
      <<head::binary-size(^n), byte, _rest::binary>> ->
        if keep?.(byte), do: take(text, keep?, n + 1), else: split(text, head, n)

      _end ->
        split(text, text, n)
    end
  end

  defp split(text, head, n), do: {head, binary_part(text, n, byte_size(text) - n)}

  defp path_byte?(byte),
    do: byte in ?a..?z or byte in ?A..?Z or byte in ?0..?9 or byte in [?_, ?., ?-]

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
      text
      |> parts()
      |> Enum.reduce({[], {false, false}}, fn
        {:path, path, _written}, {parts, at} ->
          {[json_value(Condition.read(given, path), at) | parts], at}

        {:text, plain}, {parts, at} ->
          {[plain | parts], scan(plain, at)}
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
    case parts(value) do
      [{:path, path, _written}] -> Condition.read(given, path)
      _text -> written(value, given)
    end
  end

  defp fill(value, given) when is_list(value), do: Enum.map(value, &fill(&1, given))

  defp fill(value, given) when is_non_struct_map(value),
    do: Map.new(value, fn {name, inner} -> {name, fill(inner, given)} end)

  defp fill(value, _given), do: value

  defp text(nil), do: ""
  defp text(value) when is_binary(value), do: value

  defp text(value) when is_number(value) or is_boolean(value) or is_atom(value),
    do: to_string(value)

  defp text(value), do: JSON.encode!(value)

  @kinds %{
    "number" => "number",
    "whole_number" => "number",
    "yes_no" => "true | false",
    "list" => "[…]"
  }

  @doc """
  The values a step hands on for the `fields` its author named (Extract's, an agent's answer), as
  stored: each by its name with the kind of its value and its help
  (`c:MishkaAutomation.StepType.outputs_of/1`). A row with no name yet is left out.
  """
  @spec field_values([map()] | nil) :: [MishkaAutomation.StepType.Output.entry()]
  def field_values(fields) do
    for %{"name" => name} = field <- List.wrap(fields), is_binary(name) and name != "" do
      %{name: name, kind: Map.get(@kinds, field["kind"], "text"), doc: present(field["help"])}
    end
  end

  defp present(text) when text in [nil, ""], do: nil
  defp present(text), do: text
end
