# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Transform do
  @moduledoc """
  Makes new values from the run's data without a script (#156): each name of its `set` is one
  value of its output, read by the steps after it as `steps.<id>.output.<name>`.

  A value is one of:

    * a text, filled as a signal's data is (`MishkaAutomation.StepType.Helpers.filled/2`): a text
      that is only `{{path}}` keeps the value as it is (a list, a number), one with words around
      it is a text (`"{{input.post.title}} ({{input.post.lang}})"`, a join of text);
    * `%{"path" => path}`: the value at `path` as it is (to pick or rename one);
    * `%{"length" => path}`: how many items a list (or keys a map, or letters a text) has;
    * `%{"join" => path, "with" => ", ", "field" => name}`: a list's items (or one field of
      each) written as one text; with `"total" => path` (how many there are in all, such as a
      read tool's `count`) a list that holds fewer ends with "and N more";
    * `%{"sort" => path, "by" => field}`: a list sorted, by a field of its items when given;
    * `%{"filter" => path, "where" => %{field => value}}`: the items of a list whose fields hold
      those values;
    * a number, a true or false, or nil, as it is.

  A path the run does not have gives nothing: its name is left out of the output, never a crash.
  It reads only (`effect: :none`, `repeat: :harmless`), so a sandbox run runs it too.
  """

  use MishkaAutomation.StepType,
    key: "data.transform",
    label: "Change the data",
    summary: "Picks, renames, joins, counts, sorts or filters values of the run, with no code.",
    kind: :auto,
    effect: :none,
    repeat: :harmless,
    outcomes: ["ok"],
    settings: MishkaAutomation.StepType.Transform.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.StepType.{Condition, Helpers}

  defmodule Settings do
    @moduledoc "The values it makes: a name, then a text with `{{path}}` or one rule."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      dynamic_field :set, doc: "Each name, then the value it holds (see the step type's doc)."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels, do: %{set: gettext("Values it makes")}

  @impl MishkaAutomation.StepType
  @doc "A new step makes one value, a count of the run's items."
  def seed, do: %{"set" => %{"count" => %{"length" => "input.items"}}}

  @impl MishkaAutomation.StepType
  @doc "What it makes is real in the sandbox too: the same values from the same data."
  def sample(settings, context), do: made(settings, context[:data] || %{})

  @impl Jido.Action
  def run(%{settings: settings, input: data}, _context),
    do: {:ok, %{outcome: "ok", output: made(settings, data)}}

  @doc """
  The values `settings` make from the run's `data`, by name; a name whose value the run does not
  have is left out.
  """
  @spec made(struct() | map() | nil, map()) :: map()
  def made(%{set: set}, data) when is_map(set) do
    Enum.reduce(set, %{}, fn {name, rule}, made ->
      case value(rule, data) do
        nil -> made
        value -> Map.put(made, to_string(name), value)
      end
    end)
  end

  def made(_settings, _data), do: %{}

  defp value(text, data) when is_binary(text),
    do: %{"v" => text} |> Helpers.filled(data) |> Map.get("v") |> present()

  defp value(%{"path" => path}, data), do: read(data, path)
  defp value(%{"length" => path}, data), do: data |> read(path) |> size()

  defp value(%{"join" => path} = rule, data) do
    list = read(data, path)
    with = Map.get(rule, "with", ", ")

    list
    |> picked(rule["field"])
    |> joined(with)
    |> more(size(list), read(data, rule["total"]), with)
  end

  defp value(%{"sort" => path} = rule, data), do: data |> read(path) |> sorted(rule["by"])

  defp value(%{"filter" => path, "where" => where}, data) when is_map(where),
    do: data |> read(path) |> kept(where)

  defp value(value, _data) when is_number(value) or is_boolean(value), do: value
  defp value(_rule, _data), do: nil

  defp read(data, path) when is_binary(path), do: Condition.read(data, path)
  defp read(_data, _path), do: nil

  defp present(""), do: nil
  defp present(value), do: value

  defp size(list) when is_list(list), do: length(list)
  defp size(map) when is_map(map), do: map_size(map)
  defp size(text) when is_binary(text), do: String.length(text)
  defp size(_none), do: nil

  defp joined(list, with) when is_list(list) and is_binary(with),
    do: Enum.map_join(list, with, &Helpers.written("{{v}}", %{"v" => &1}))

  defp joined(_none, _with), do: nil

  defp more(text, shown, total, with)
       when is_binary(text) and is_integer(shown) and is_integer(total) and total > shown,
       do:
         text <> with <> plain("default", gettext_noop("and {$count} more"), count: total - shown)

  defp more(text, _shown, _total, _with), do: text

  defp picked(list, field) when is_list(list) and is_binary(field),
    do: Enum.map(list, &field(&1, field))

  defp picked(value, _field), do: value

  defp sorted(list, nil) when is_list(list), do: Enum.sort(list)
  defp sorted(list, by) when is_list(list), do: Enum.sort_by(list, &field(&1, by))
  defp sorted(_none, _by), do: nil

  defp kept(list, where) when is_list(list),
    do:
      Enum.filter(list, fn item ->
        Enum.all?(where, fn {key, want} -> field(item, key) == want end)
      end)

  defp kept(_none, _where), do: nil

  defp field(item, key) when is_map(item), do: Map.get(item, key)
  defp field(_item, _key), do: nil
end
