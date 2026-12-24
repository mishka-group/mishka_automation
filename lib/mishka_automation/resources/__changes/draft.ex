# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Draft do
  @moduledoc """
  Puts a draft (`MishkaAutomation.Workflow.Draft`) on a workflow changeset: the draft itself, what
  compiling and building it says (`draft_problems`, through
  `MishkaAutomation.Workflow.Draft.definition/1`), and the name and level read from it, so the
  list shows what the Builder shows.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Logger

  alias Ash.Changeset
  alias MishkaAutomation.Workflow

  @doc "Sets the draft and everything read from it."
  @spec put(Changeset.t(), map()) :: Changeset.t()
  def put(changeset, draft) when is_map(draft) do
    changeset
    |> Changeset.force_change_attributes(%{
      draft: draft,
      draft_problems: problems(draft, changeset.tenant)
    })
    |> put_name(draft)
    |> put_level(draft)
  end

  @doc """
  What is wrong with a draft, one plain map per problem (`"message"`, and `"field"`, `"group"`,
  `"step"`, `"pipe"` or `"trigger"`, a trigger's place from 1, when the problem has one). A draft that builds has only its
  warnings (`Workflow.Draft.warnings/3` for the site `site_id`, marked `"warning" => true`), or
  `[]`; one that does not has those of its starts beside its errors.
  """
  @spec problems(map(), String.t() | nil) :: [map()]
  def problems(draft, site_id \\ nil) do
    case Workflow.Draft.definition(draft) do
      {:ok, definition} ->
        draft |> Workflow.Draft.warnings(definition, site_id) |> Enum.map(&warning/1)

      {:error, errors} ->
        listed(errors) ++ Enum.map(Workflow.Draft.start_warnings(draft), &warning/1)
    end
  end

  # a warning is shown with the problems, marked so, and never stops a publish
  defp warning(found) do
    found
    |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)
    |> Map.put("warning", true)
  end

  @doc "guarded_struct errors as the plain problem maps of `problems/1`."
  @spec listed([map()]) :: [map()]
  def listed(errors), do: Enum.flat_map(errors, &flatten(&1, nil))

  @where [:group, :step, :pipe, :trigger]

  defp flatten(%{errors: [_ | _] = inner} = error, parent) do
    Enum.flat_map(
      inner,
      &flatten(Map.merge(Map.take(error, @where), &1), path(parent, error))
    )
  end

  defp flatten(error, parent) do
    field = path(parent, error)

    found =
      Enum.reduce(
        @where,
        %{"field" => field, "message" => sentence(error, field)},
        &maybe(&2, to_string(&1), Map.get(error, &1))
      )

    [found]
  end

  # guarded_struct's own words for a key it does not know and a required key left out name no
  # key; an admin reads which one instead, and the raw text goes to the log. A pipe's condition
  # holding a key a condition does not have is said as the pipe's admin can mend it.
  defp sentence(%{action: :authorized_fields, pipe: _pipe} = error, "condition." <> _key) do
    Logger.info("automation draft refused: #{inspect(error)}")

    gettext(
      "This pipe's condition is not written the way a condition is. Open the pipe and set When again."
    )
  end

  defp sentence(%{action: :authorized_fields, field: field} = error, _path) do
    Logger.info("automation draft refused: #{inspect(error)}")

    plain(
      "default",
      gettext_noop("\"{$field}\" is not part of a workflow. Remove it from the draft."),
      field: field
    )
  end

  defp sentence(%{action: action, field: field} = error, _path)
       when action in [:required_fields, :not_empty] do
    Logger.info("automation draft refused: #{inspect(error)}")
    plain("default", gettext_noop("{$field} is required."), field: label(field))
  end

  # A box of names and values holds a text its JSON could not be read from.
  defp sentence(%{action: :map, field: field}, _path) do
    plain("default", gettext_noop("{$field} must be a JSON object, such as {$example}."),
      field: label(field),
      example: ~s({"title": "Hello"})
    )
  end

  defp sentence(error, _path), do: Map.get(error, :message, "")

  @acronyms ~w(url id http json api ai)

  @doc "A settings field's name as a person reads it: `:timeout_ms` is \"Timeout ms\"."
  @spec label(atom() | String.t()) :: String.t()
  def label(field) do
    field
    |> to_string()
    |> String.split("_")
    |> Enum.map_join(" ", &word/1)
    |> then(&(String.upcase(String.first(&1)) <> String.slice(&1, 1..-1//1)))
  end

  defp word(word) when word in @acronyms, do: String.upcase(word)
  defp word(word), do: word

  defp path(nil, %{field: field}), do: to_string(field)
  defp path(parent, %{field: field}), do: parent <> "." <> to_string(field)
  defp path(parent, _error), do: parent

  defp maybe(map, _key, nil), do: map
  defp maybe(map, key, value), do: Map.put(map, key, value)

  defp put_name(changeset, draft), do: name(changeset, get(draft, ["meta", "name"]))

  defp name(changeset, name) when is_binary(name),
    do: clean_name(changeset, name |> String.split() |> Enum.join(" "))

  defp name(changeset, _name), do: changeset

  defp clean_name(changeset, ""), do: changeset

  defp clean_name(changeset, name),
    do: Changeset.force_change_attribute(changeset, :name, String.slice(name, 0, 120))

  defp put_level(changeset, draft), do: level(changeset, get(draft, ["limits", "level"]))

  defp level(changeset, level) when level in 1..4,
    do: Changeset.force_change_attribute(changeset, :level, level)

  defp level(changeset, _level), do: changeset

  @doc "Reads a value of a draft by its string keys, or the same keys as atoms a caller used."
  @spec get(map(), [String.t()]) :: term()
  def get(draft, keys), do: Enum.reduce_while(keys, draft, &read/2)

  defp read(key, %{} = current) when is_map_key(current, key),
    do: {:cont, Map.fetch!(current, key)}

  defp read(key, %{} = current), do: {:cont, atom_key(current, key)}
  defp read(_key, _current), do: {:halt, nil}

  defp atom_key(map, key) do
    Map.get(map, String.to_existing_atom(key))
  rescue
    ArgumentError -> nil
  end
end
