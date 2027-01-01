# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.RunStart do
  @moduledoc """
  What the "Run now" form (`MishkaAutomation.Resources.Fragments.RunAdmin`) sends of what its boxes
  hold. A box is text, and a run's input is not always: the boxes show a number, a list or a group
  as JSON (`boxed/1`), and one nobody changed sends the value itself (`unchanged/2`). In a workflow
  with no input shape, where nothing says what a value is, one typed as a JSON object or list is sent
  as one (`sent/2`), so what a webhook sends can be tried by hand. `read/4` is the input its boxes
  stand for, as the workflow would take it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Schema
  alias MishkaAutomation.Workflow.{Definition, Draft}

  @doc "A value of a run's input as its box shows it: text as it is, anything else as JSON."
  @spec boxed(term()) :: String.t()
  def boxed(value) when is_binary(value), do: value
  def boxed(value), do: JSON.encode!(value)

  @doc """
  The form's `values` with each input box nobody changed holding the value it was opened with
  (`input_given` of the form's `defaults`, an earlier run's input).
  """
  @spec unchanged(map(), map() | nil) :: map()
  def unchanged(%{"input" => %{} = input} = values, %{input_given: %{} = given}) do
    kept =
      Map.new(input, fn {name, text} ->
        case given do
          %{^name => value} -> {name, if(boxed(value) == text, do: value, else: text)}
          _typed -> {name, text}
        end
      end)

    %{values | "input" => kept}
  end

  def unchanged(values, _defaults), do: values

  @doc """
  The `before_save` hook of a form that asks for a run's input: `params` with what its boxes stand for
  (`sent/2`), or `{:halt, sentence}`.
  """
  @spec before_save(map(), map()) :: map() | {:halt, String.t()}
  def before_save(%{"form" => values} = params, state) do
    with %{} = sent <- sent(values, state.defaults), do: Map.put(params, "form", sent)
  end

  @doc """
  A form's row (`t:MishkaAutomation.Schema.input_row/0`) for the name `name` nothing but its `value`
  tells of: an object or a list is typed as JSON (`json?`), in a box of more lines.
  """
  @spec row(String.t(), term()) :: Schema.input_row()
  def row(name, value) when is_map(value) or is_list(value),
    do: %{name: name, placeholder: "value", kind: :lines, json?: true}

  def row(name, _value), do: %{name: name, placeholder: "value"}

  @doc """
  The form's `values` with what its input boxes stand for: `unchanged/2`, then a box that holds a JSON
  object or list as that value, and one that was opened with a number or a yes or no as one again. In a
  workflow with an input shape, which casts its texts itself, that is only for a box opened with such a
  value; `free?` of the form's `defaults` says that there is no shape.

  Text that opens like JSON and is none is `{:halt, sentence}`, which names the box and what is wrong,
  in a box whose value is known to be JSON (`json?` of its row) and, with no shape, in a row the person
  added. In any other box it may be meant as text, and a value the steps read into is refused under
  its own box (`MishkaAutomation.Schema.read_groups/2`).
  """
  @spec sent(map(), map() | nil) :: map() | {:halt, String.t()}
  def sent(values, defaults), do: values |> unchanged(defaults) |> as_json(defaults)

  defp as_json(%{"input" => %{} = input} = values, %{input_rows: rows} = defaults) do
    {added, named} = Map.pop(input, "__extra", %{})
    json = for %{json?: true, name: name} <- rows, do: name
    free? = defaults[:free?] == true

    boxes =
      for {name, text} <- named, do: {name, typed(text, defaults[:input_given][name], free?)}

    added =
      for {row, %{"name" => _name, "value" => text} = one} <- added,
          do: {row, %{one | "value" => typed(text, nil, free?)}}

    meant =
      Enum.filter(boxes, &(elem(&1, 0) in json)) ++
        if(free?, do: for({_row, one} <- added, do: {one["name"], one["value"]}), else: [])

    case Enum.find(meant, &broken?(elem(&1, 1))) do
      nil -> %{values | "input" => boxes |> Map.new() |> with_added(added)}
      {name, broken} -> {:halt, wrong(name, broken)}
    end
  end

  defp as_json(values, _defaults), do: values

  # The rows a person added, as `MishkaAutomationWeb.FieldTypes.RunInput` posts them.
  defp with_added(input, []), do: input
  defp with_added(input, added), do: Map.put(input, "__extra", Map.new(added))

  defp typed(text, given, free?) when is_binary(text) do
    case JSON.decode(text) do
      {:ok, value} -> if(taken?(value, given, free?), do: value, else: text)
      {:error, _no_json} -> text
    end
  end

  defp typed(value, _given, _free?), do: value

  defp taken?(value, given, free?) when is_map(value) or is_list(value),
    do: free? or is_map(given) or is_list(given)

  defp taken?(value, given, _free?) when is_number(value), do: is_number(given)
  defp taken?(value, given, _free?) when is_boolean(value), do: is_boolean(given)
  defp taken?(_value, _given, _free?), do: false

  # An object or a list by how it opens, also with the quotes of its first name forgotten or curled.
  defp broken?(text) when is_binary(text),
    do:
      text =~ ~r/^\s*(\{\s*(["'}“]|[\w-]+\s*:)|\[\s*["'{\[“])/u and
        match?({:error, _why}, JSON.decode(text))

  defp broken?(_value), do: false

  defp wrong(name, text) do
    {:error, why} = JSON.decode(text)

    gettext(
      "{$name} is not valid JSON: {$why} Write an object as {$object} and a list as {$list}.",
      name: name,
      why: why(why, text),
      object: ~s({"name": "value"}),
      list: ~s(["value"])
    )
  end

  defp why({:unexpected_end, _at}, _text),
    do: gettext("it ends too early, with a quote or a bracket still open.")

  defp why({_wrong, at, _byte}, text) do
    <<_read::binary-size(^at), rest::binary>> = text

    gettext("this cannot stand where it does: {$text}",
      text: rest |> String.slice(0, 20) |> String.trim()
    )
  end

  @doc "The form's `values` without stand-in outputs unless the sandbox is on, which alone takes them."
  @spec stand_ins(map()) :: map()
  def stand_ins(%{"sandbox" => on} = values) when on in ["true", true], do: values
  def stand_ins(values), do: Map.put(values, "stand_ins", %{})

  @doc """
  The input the boxes `given` stand for in a workflow of `draft` on `site_id`, blank ones left out:
  cast by its input shape, with the file picked in place of a box; without a shape as given, a value
  its steps read into as JSON (`MishkaAutomation.Schema.read_groups/2`). Each refused name is an
  error of its own box.
  """
  @spec read(map(), String.t(), map(), String.t() | nil) ::
          {:ok, map()} | {:error, [Ash.Error.t()]}
  def read(draft, site_id, given, file_id \\ nil) do
    given = Map.reject(given, fn {_name, value} -> value in [nil, ""] end)

    read =
      case Draft.definition(draft, site_id) do
        {:ok, %{inputs: %{} = shape}} ->
          Schema.cast(shape, Schema.with_file(shape, given, file_id))

        _no_shape ->
          Schema.read_groups(given, Definition.input_groups(draft))
      end

    with {:error, errors} <- read, do: {:error, Enum.map(errors, &refused/1)}
  end

  defp refused(%{field: "", message: message}),
    do: InvalidAttribute.exception(field: :input, message: message)

  defp refused(%{field: path, message: message}) do
    [name | _inner] = String.split(path, ".")
    InvalidAttribute.exception(field: name, path: [:input], message: message)
  end
end
