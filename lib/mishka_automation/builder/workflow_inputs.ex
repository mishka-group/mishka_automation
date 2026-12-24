# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.WorkflowInputs do
  @moduledoc """
  "What a run starts with" in the builder's Workflow tab (#132): the workflow's `inputs`, the
  shape of the values a run starts with (`MishkaAutomation.Schema`), built field by field (a name,
  a label, a type, whether it is required and a default; added and removed row by row, as a
  question's form is), saved as you type (`MishkaAutomation.Builder.Typed`), one undo step each.
  The rail moves a field up or down with `moved/3`, one undo step too.

  The shape rides in the builder graph's `meta` under `"draft"` (`MishkaAutomationWeb.Builder.Document`),
  so each change is the graph with its new shape (`op/2`). A list or a group opens the fields of its
  item under it (`MishkaAutomation.Builder.ItemFields`), and a choice opens a box with one choice on
  each line. What a field holds beyond the form's columns (its help, format, bounds, or fields two
  levels deep, set in the Code view) stays with it while it keeps its type, found by its name, or by its place when it was
  renamed. A row with no name is left out, and no row at all takes the shape away. The Audit
  refuses a shape `MishkaAutomation.Schema.builder/1` refuses, through the draft's definition.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{ItemFields, Typed, WorkflowInputs}

  @columns ~w(name label type required default)
  @as_text ~w(string text date datetime select)

  mishka_gervaz do
    form do
      identity do
        name :workflow_inputs
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :fields, :nested do
          readonly &WorkflowInputs.looking?/1

          row_label fn _field, index ->
            dgettext("mishka_gervaz", "Field {$n}", n: index + 1)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "What a run starts with") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add an input") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A run reads each one as input.<name>: small letters, digits and _. A list or a group opens the fields of its item. A choice is read in small letters, with _ for a space."
              )
            end
          end

          nested_field :name, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Name") end
              placeholder "order_id"
            end
          end

          nested_field :label, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Label") end
            end
          end

          nested_field :type, :select do
            options [
              {dgettext_noop("mishka_gervaz", "Short text"), "string"},
              {dgettext_noop("mishka_gervaz", "Long text"), "text"},
              {dgettext_noop("mishka_gervaz", "Whole number"), "integer"},
              {dgettext_noop("mishka_gervaz", "Number"), "float"},
              {dgettext_noop("mishka_gervaz", "Yes or no"), "boolean"},
              {dgettext_noop("mishka_gervaz", "Date"), "date"},
              {dgettext_noop("mishka_gervaz", "Date and time"), "datetime"},
              {dgettext_noop("mishka_gervaz", "One of some choices"), "select"},
              {dgettext_noop("mishka_gervaz", "Some of some choices"), "multi_select"},
              {dgettext_noop("mishka_gervaz", "A group of fields"), "group"},
              {dgettext_noop("mishka_gervaz", "A list"), "list"}
            ]

            ui do
              label fn -> dgettext("mishka_gervaz", "Type") end
            end
          end

          nested_field :required, :checkbox do
            ui do
              label fn -> dgettext("mishka_gervaz", "Required") end
            end
          end

          nested_field :default, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Default") end
            end
          end

          nested_field :choices, :textarea do
            visible &ItemFields.chooses?/1

            ui do
              label fn -> dgettext("mishka_gervaz", "Choices, one on each line") end
            end
          end

          nested_field :fields, :key_list do
            visible &ItemFields.holds?/1
            options ItemFields.keys()

            ui do
              label fn -> dgettext("mishka_gervaz", "What one item holds") end
              add_label fn -> dgettext("mishka_gervaz", "+ Add a field of the item") end
              remove_label fn -> dgettext("mishka_gervaz", "Remove") end
            end
          end
        end
      end

      events ItemFields

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc "Whether the form shows a snapshot the builder only looks at: then nothing in it changes."
  @spec looking?(map()) :: boolean()
  def looking?(%{defaults: %{looked: looked}}) when is_binary(looked), do: true
  def looking?(_state), do: false

  @doc "The input shape a builder graph holds, or `nil` when the workflow has none."
  @spec of(map()) :: map() | nil
  def of(document) do
    case get_in(document.meta || %{}, ["draft", "inputs"]) do
      %{} = inputs -> inputs
      _none -> nil
    end
  end

  @doc "The fields of an input shape, as stored: a list of string-keyed maps."
  @spec fields(map() | nil) :: [map()]
  def fields(%{"fields" => fields}) when is_list(fields), do: Enum.filter(fields, &is_map/1)
  def fields(_inputs), do: []

  @doc """
  The form's rows of an input shape: each field's five columns, its default as the text the box
  shows (JSON for a value that is not text), and the rows of the fields its item holds.
  """
  @spec rows(map() | nil) :: [map()]
  def rows(inputs) do
    for field <- fields(inputs) do
      %{
        "name" => field["name"],
        "label" => field["label"],
        "type" => field["type"] || "string",
        "required" => field["required"] == true,
        "default" => shown(field["default"]),
        "choices" => choice_lines(field),
        "fields" => item_rows(field)
      }
    end
  end

  @doc "The words of a field's choices as the form's box holds them, one on each line."
  @spec choice_lines(map()) :: String.t() | nil
  def choice_lines(%{"options" => [_first | _more] = options}),
    do: Enum.map_join(options, "\n", &(&1["label"] || &1["value"]))

  def choice_lines(_field), do: nil

  @doc "The rows of the fields a list's item or a group holds, as the form draws them."
  @spec item_rows(map()) :: [map()]
  def item_rows(field) do
    for inner <- fields(field) do
      %{
        "name" => inner["name"],
        "label" => inner["label"],
        "type" => inner["type"] || "string",
        "required" => inner["required"] == true
      }
    end
  end

  defp shown(nil), do: nil
  defp shown(text) when is_binary(text), do: text
  defp shown(value), do: JSON.encode!(value)

  @doc """
  The input shape the form's `rows` (a list, or the index-keyed map a form posts) make from the
  `stored` one: `nil` when no row has a name.
  """
  @spec from_rows(map() | list() | nil, map() | nil) :: map() | nil
  def from_rows(rows, stored), do: rows |> made(fields(stored)) |> shaped(stored)

  defp made(rows, was) do
    rows = rows |> listed() |> Enum.filter(&named?/1)
    names = MapSet.new(rows, &String.trim(&1["name"]))

    rows
    |> Enum.with_index()
    |> Enum.map(fn {row, at} -> field(row, kept(was, row, at, names)) end)
  end

  defp shaped([], _stored), do: nil
  defp shaped(fields, %{} = stored), do: Map.put(stored, "fields", fields)
  defp shaped(fields, _none), do: %{"fields" => fields}

  @doc "The rows of a nested field as the browser sends them, in their order: a map by index, or a list."
  @spec listed(map() | list() | nil) :: [map()]
  def listed(%{} = rows),
    do:
      rows
      |> Map.delete("_empty")
      |> Enum.sort_by(fn {index, _row} -> String.to_integer(index) end)
      |> Enum.map(&elem(&1, 1))

  def listed(rows) when is_list(rows), do: rows
  def listed(_none), do: []

  defp named?(%{"name" => name}) when is_binary(name), do: String.trim(name) != ""
  defp named?(_row), do: false

  # The stored field a row stands for: the one of its name, else the one at its place when that
  # one's name is gone from the rows (it was renamed).
  defp kept(was, row, at, names) do
    name = String.trim(row["name"])

    case Enum.find(was, &(&1["name"] == name)) do
      nil -> renamed(Enum.at(was, at), names)
      field -> field
    end
  end

  defp renamed(%{"name" => name} = field, names) do
    case MapSet.member?(names, name) do
      true -> %{}
      false -> field
    end
  end

  defp renamed(_none, _names), do: %{}

  defp field(row, stored) do
    name = String.trim(row["name"])
    type = blank(row["type"]) || stored["type"] || "string"

    stored
    |> extras(type)
    |> Map.merge(%{
      "name" => name,
      "label" => blank(row["label"]) || name,
      "type" => type,
      "required" => row["required"] in [true, "true", "on"]
    })
    |> inner(row, stored, type)
    |> choices(row, type)
    |> default(row, stored, type)
  end

  # The fields one item of a list or a group holds, for a row that says them. A field that becomes a
  # list or a group from another type sends none yet.
  defp inner(field, %{"fields" => rows}, stored, type) when type in ~w(group list),
    do: Map.put(field, "fields", made(rows, fields(stored)))

  defp inner(field, _row, _stored, _type), do: field

  # The choices of a select: the lines a person types, or the list an agent says, each its words or a
  # map with its value. A choice that keeps its words keeps the value and the note it was stored with.
  defp choices(field, row, type) when type in ~w(select multi_select) do
    case row["options"] || row["choices"] do
      lines when is_binary(lines) ->
        put_choices(field, lines |> String.split("\n") |> Enum.map(&String.trim/1))

      list when is_list(list) ->
        put_choices(field, list)

      _unsaid ->
        field
    end
  end

  defp choices(field, _row, _type), do: field

  defp put_choices(field, said) do
    stored = Map.new(field["options"] || [], &{&1["label"], &1})

    options =
      said
      |> Enum.reject(&(&1 in ["", nil]))
      |> Enum.with_index(1)
      |> Enum.map(fn {choice, at} -> choice(choice, at, stored) end)
      |> Enum.uniq_by(&(is_map(&1) && &1["value"]))

    Map.put(field, "options", options)
  end

  defp choice(words, at, stored) when is_binary(words),
    do: stored[words] || %{"value" => value(words, at), "label" => words}

  defp choice(%{"value" => value} = choice, _at, _stored),
    do: Map.put_new(choice, "label", to_string(value))

  defp choice(other, _at, _stored), do: other

  # Words with no letter a value may hold (Arabic, say) are read by their place.
  defp value(words, at) do
    words
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "_")
    |> String.trim("_")
    |> String.slice(0, 64)
    |> case do
      "" -> "choice_#{at}"
      value -> value
    end
  end

  # Rows with no column for a default (a question's form) leave the field's own as it was.
  defp default(field, %{"default" => typed}, _stored, type),
    do: with_default(field, blank(typed), type)

  defp default(field, _row, %{"type" => type, "default" => kept}, type),
    do: Map.put(field, "default", kept)

  defp default(field, _row, _stored, _type), do: field

  # A field keeps what it holds beyond the form's columns while its type stays; a new type keeps
  # only its help.
  defp extras(%{"type" => type} = stored, type), do: Map.drop(stored, @columns)
  defp extras(stored, _other), do: Map.take(stored, ["help"])

  defp with_default(field, nil, _type), do: field
  defp with_default(field, text, type) when type in @as_text, do: Map.put(field, "default", text)

  defp with_default(field, text, _type) do
    case JSON.decode(text) do
      {:ok, value} -> Map.put(field, "default", value)
      {:error, _not_json} -> Map.put(field, "default", text)
    end
  end

  defp blank(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      text -> text
    end
  end

  defp blank(_value), do: nil

  @doc """
  The input shape with its field at `at` (from 0) moved one place `by` (`-1` up, `1` down);
  the shape as it is when there is no place to move it to.
  """
  @spec moved(map() | nil, non_neg_integer(), -1 | 1) :: map() | nil
  def moved(%{"fields" => fields} = inputs, at, by) when is_list(fields) do
    to = at + by

    case to >= 0 and to < length(fields) and at >= 0 and at < length(fields) do
      true ->
        field = Enum.at(fields, at)
        Map.put(inputs, "fields", fields |> List.delete_at(at) |> List.insert_at(to, field))

      false ->
        inputs
    end
  end

  def moved(inputs, _at, _by), do: inputs

  @doc """
  The builder op that gives `document` (the editor's graph) the input shape `inputs`, or none when
  it holds that shape already: the graph again with the shape in its `meta`, one undo step.
  """
  @spec op(map(), map() | nil) :: [map()]
  def op(document, inputs) do
    case of(document) == inputs do
      true ->
        []

      false ->
        graph = MishkaCmsBuilder.Graph.dump(document)
        meta = graph.meta || %{}
        draft = Map.put(meta["draft"] || %{}, "inputs", inputs)
        [%{"kind" => "replace", "graph" => %{graph | meta: Map.put(meta, "draft", draft)}}]
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:fields]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :fields, {:array, :map}, public?: true, default: []
  end
end
