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

  require Ash.Query
  require Logger

  alias Ash.Changeset
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Workflow

  @where [:group, :step, :pipe, :trigger]
  @read_again [:draft, :level, :state]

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

  @typedoc """
  What a change makes of a workflow's draft (`put_newest/3`): given the workflow as it is then, the
  new draft, or the field it is refused on and why.
  """
  @type edit :: (map() -> map() | {:error, atom(), String.t()})

  @doc """
  Puts the draft that `edit` makes of the workflow's own, for a change of one part of a draft (its level,
  its memory limits, its name). The workflow is read again and held as the action begins: when its draft,
  level or state moved since it was read, `edit` runs again on the newest, so what the builder saved
  meanwhile is kept and a level that moved meanwhile is the one the change meets. One read more.

  `edit` takes the workflow with its `draft` (never nil, its `limits.level` the level the workflow
  has), `level` and `state`. `put` writes the draft on the changeset (`put/2`).
  """
  @spec put_newest(Changeset.t(), edit(), (Changeset.t(), map() -> Changeset.t())) ::
          Changeset.t()
  def put_newest(changeset, edit, put \\ &put/2) do
    changeset
    |> edited(changeset.data, edit, put)
    |> Changeset.before_action(&on_newest(&1, edit, put))
  end

  defp on_newest(%{data: read} = changeset, edit, put) do
    case newest(changeset) do
      nil -> changeset
      newest -> if moved?(read, newest), do: edited(changeset, newest, edit, put), else: changeset
    end
  end

  defp moved?(read, newest), do: Map.take(read, @read_again) != Map.take(newest, @read_again)

  defp newest(%{data: %{id: id, site_id: site_id}, resource: resource}) do
    resource
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select(@read_again)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp edited(changeset, workflow, edit, put) do
    case edit.(%{workflow | draft: at_its_level(workflow)}) do
      {:error, field, message} -> Changeset.add_error(changeset, field: field, message: message)
      draft -> put.(changeset, draft)
    end
  end

  # A draft whose level is not the workflow's (a save that began before the level moved) is put right.
  defp at_its_level(%{draft: nil}), do: %{}

  defp at_its_level(%{draft: draft, level: level}) do
    case get(draft, ["limits", "level"]) do
      held when held in [nil, level] -> draft
      _older -> in_block(draft, "limits", "level", level)
    end
  end

  @doc """
  Refuses on `:draft` what `draft` holds of the wrong kind (`MishkaAutomation.Workflow.Readable`),
  each said with its step, group, pipe or trigger, less what the workflow's draft `held` already:
  the doors a draft comes in by (a save, a new workflow's draft or import, a template) ask it, so
  no page meets such a value later. A value that is not allowed is kept and is a problem of it.
  """
  @spec refuse_kinds(Changeset.t(), map(), map() | nil) :: Changeset.t()
  def refuse_kinds(changeset, draft, held \\ nil) do
    for sentence <- Workflow.Readable.refusals(draft, held),
        reduce: changeset,
        do: (changeset -> Changeset.add_error(changeset, field: :draft, message: sentence))
  end

  @doc """
  Refuses on `:draft` a key typed into a step's headers that the workflow's draft `held` does not
  have (`MishkaAutomation.Workflow.TypedKeys.refused/2`), said with its step: a draft that is
  saved, started, copied or kept under a name never takes one in.
  """
  @spec refuse_keys(Changeset.t(), map() | nil, map() | nil) :: Changeset.t()
  def refuse_keys(changeset, draft, held \\ nil) do
    case Workflow.TypedKeys.refused(draft, held) do
      nil ->
        changeset

      {step, n, sentence} ->
        Changeset.add_error(changeset, field: :draft, message: said(sentence, "steps", step, n))
    end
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
        {read, _unread} = Workflow.Readable.split(draft)
        listed(errors) ++ Enum.map(Workflow.Draft.start_warnings(read), &warning/1)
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
  def listed(errors) do
    for {error, field, message} <- leaves(errors) do
      Enum.reduce(
        @where,
        %{"field" => field, "message" => message},
        &maybe(&2, to_string(&1), Map.get(error, &1))
      )
    end
  end

  @doc """
  Each problem inside guarded_struct `errors`, however deep: the error itself with the part it is
  on, the path of its field with dots (`"limits.max_cost"`), and its sentence.
  """
  @spec leaves([map()]) :: [{map(), String.t() | nil, String.t()}]
  def leaves(errors), do: Enum.flat_map(errors, &flatten(&1, nil))

  @doc """
  A problem's sentence led by the part it is on, as a reader away from the canvas needs it: the
  `list` of the draft the part is in, the part as the draft keeps it, and its place from 1.
  """
  @spec said(String.t(), String.t() | nil, map() | nil, pos_integer() | nil) :: String.t()
  def said(message, "steps", part, n),
    do: gettext("Step \"{$name}\": {$message}", name: named(part, "id", n), message: message)

  def said(message, "groups", part, n),
    do: gettext("Group \"{$name}\": {$message}", name: named(part, "key", n), message: message)

  def said(message, "pipes", _part, n) when is_integer(n),
    do: gettext("Pipe {$n}: {$message}", n: n, message: message)

  def said(message, "triggers", _part, n) when is_integer(n),
    do: gettext("Trigger {$n}: {$message}", n: n, message: message)

  def said(message, _list, _part, _n), do: message

  defp named(part, key, n), do: part["name"] || part[key] || to_string(n)

  defp flatten(%{errors: [_ | _] = inner} = error, parent) do
    Enum.flat_map(
      inner,
      &flatten(Map.merge(Map.take(error, @where), &1), path(parent, error))
    )
  end

  defp flatten(error, parent) do
    field = path(parent, error)
    [{error, field, sentence(error, field)}]
  end

  # guarded_struct's own words for a key it does not know and a required key left out name no
  # key; an admin reads which one instead, and the raw text goes to the log. A pipe's condition
  # holding a key a condition does not have is said as the pipe's admin can mend it.
  defp sentence(%{action: :authorized_fields, pipe: _pipe} = error, "condition." <> _key) do
    Logger.info("automation draft refused: #{Raised.kinds(error)}")

    gettext(
      "This pipe's condition is not written the way a condition is. Open the pipe and set When again."
    )
  end

  defp sentence(%{action: :authorized_fields, field: field} = error, _path) do
    Logger.info("automation draft refused: #{Raised.kinds(error)}")

    plain(
      "default",
      gettext_noop("\"{$field}\" is not part of a workflow. Remove it from the draft."),
      field: field
    )
  end

  defp sentence(%{action: action, field: field} = error, _path)
       when action in [:required_fields, :not_empty] do
    Logger.info("automation draft refused: #{Raised.kinds(error)}")
    plain("default", gettext_noop("{$field} is required."), field: error[:label] || label(field))
  end

  @examples %{
    "checks" => ~s([{"check": "rule.length"}]),
    "condition" => ~s({"value": "input.total", "is": "gt", "compared_with": "100"}),
    "groups" => ~s([{"key": "read", "name": "Read"}]),
    "inputs" => ~s({"fields": []}),
    "knowledge" => ~s({"reads": []}),
    "limits" => ~s({"max_steps": 100}),
    "meta" => ~s({"name": "Weekly digest"}),
    "pipes" => ~s([{"from": "read", "to": "write"}]),
    "position" => ~s({"x": 40, "y": 40}),
    "retry" => ~s({"max_attempts": 3}),
    "rules" => ~s({"max_parallel": 5}),
    "rules.retry" => ~s({"times": 2}),
    "sandbox" => ~s({"mode": "run"}),
    "route" => ~s({"from": "right", "to": "left"}),
    "steps" => ~s([{"id": "read", "type": "http", "name": "Read"}]),
    "triggers" => ~s([{"type": "manual"}])
  }

  # A block given as something else, and a box of names and values whose text is no JSON.
  defp sentence(%{action: action, field: field}, path) when action in [:map, :bad_parameters] do
    plain("default", gettext_noop("{$field} must be a JSON object, such as {$example}."),
      field: label(field),
      example: @examples[path] || ~s({"title": "Hello"})
    )
  end

  defp sentence(%{action: :list, field: field}, path) do
    plain("default", gettext_noop("{$field} must be a list, such as {$example}."),
      field: label(field),
      example: @examples[path] || "[]"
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

  @doc """
  `draft` with `value` at `key` of its own `block` (`"limits"`, `"meta"`). A block of the wrong
  kind stays as it was stored: the check says it until someone mends it.
  """
  @spec in_block(map(), String.t(), String.t(), term()) :: map()
  def in_block(draft, block, key, value) do
    case Map.get(draft, block) || %{} do
      %{} = held -> Map.put(draft, block, Map.put(held, key, value))
      _wrong_kind -> draft
    end
  end

  @doc """
  Reads a value of a draft by its string keys, or the same keys as atoms a caller used. A value of the
  wrong kind on the way reads as nil.
  """
  @spec get(term(), [String.t()]) :: term()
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
