# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.RunStart do
  @moduledoc """
  What the "Run now" form (`MishkaAutomation.Resources.Fragments.RunAdmin`) sends of what its boxes
  hold. A box is text, and a run's input is not always: the boxes show a number, a list or a group
  as JSON (`boxed/1`), and one nobody changed sends the value itself (`unchanged/2`). `read/4` is
  the input its boxes stand for, as the workflow would take it.
  """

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
          Schema.read_groups(given, Definition.input_groups(draft["steps"]))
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
