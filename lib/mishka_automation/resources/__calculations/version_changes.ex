# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.VersionChanges do
  @moduledoc """
  What a `MishkaAutomation.Version` changed against the one before it, as the chips of a version
  card say (#56): steps added, removed and changed (by their id: a new name, type, settings or
  group), the triggers, and the pipes. The first version has every step added. The versions before
  are read in one query for every version being loaded, one more when a version that was never live
  (`MishkaAutomation.VersionShare`) stands between two that were, and a draft is compared the same way
  with `diff/2`.
  """

  use Ash.Resource.Calculation

  require Ash.Query

  alias MishkaAutomation.Workflow.{Definition, Draft}

  @impl true
  def load(_query, _opts, _context), do: [:workflow_id, :number, :definition]

  @impl true
  def calculate(versions, _opts, context) do
    first = versions |> Enum.map(&{&1.workflow_id, &1.number - 1}) |> read_at(context)
    before = first |> skipped(versions, context) |> read_at(context) |> Map.merge(first)

    Enum.map(versions, fn version ->
      between(at(before, version.workflow_id, version.number - 1), version.definition)
    end)
  end

  # The newest definition up to `number`.
  defp at(_before, _workflow_id, 0), do: nil

  defp at(before, workflow_id, number) do
    case before do
      %{{^workflow_id, ^number} => definition} -> definition
      _never_live -> at(before, workflow_id, number - 1)
    end
  end

  # Where the version before was never live, the numbers of those that were.
  defp skipped(first, versions, context) do
    gaps =
      for %{workflow_id: id, number: number} <- versions,
          number > 1,
          not is_map_key(first, {id, number - 1}),
          do: {id, number}

    case gaps do
      [] ->
        []

      gaps ->
        lived = lived(gaps, context)

        for {id, number} <- gaps,
            before = Enum.find(lived[id] || [], &(&1 < number)),
            uniq: true,
            do: {id, before}
    end
  end

  defp lived(gaps, context) do
    ids = gaps |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    MishkaAutomation.Version
    |> Ash.Query.filter(workflow_id in ^ids and not candidate)
    |> Ash.Query.select([:workflow_id, :number])
    |> Ash.Query.sort(number: :desc)
    |> Ash.read!(authorize?: false, tenant: context.tenant)
    |> Enum.group_by(& &1.workflow_id, & &1.number)
  end

  defp read_at([], _context), do: %{}

  defp read_at(pairs, context) do
    workflow_ids = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    numbers = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    MishkaAutomation.Version
    |> Ash.Query.filter(workflow_id in ^workflow_ids and number in ^numbers and not candidate)
    |> Ash.Query.select([:workflow_id, :number, :definition])
    |> Ash.read!(authorize?: false, tenant: context.tenant)
    |> Map.new(&{{&1.workflow_id, &1.number}, &1.definition})
  end

  @doc """
  `diff/2` of two versions as they are kept, each in the shape of today
  (`MishkaAutomation.Workflow.Definition.today/1`): a field that came with an update between them is
  no change.
  """
  @spec between(map() | nil, map()) :: [map()]
  def between(nil, now), do: diff(nil, now)
  def between(before, now), do: diff(Definition.today(before), Definition.today(now))

  @doc """
  What `now` changed against `before` (two definitions or drafts, `before` nil for the first): a
  list of `%{kind: kind, count: n}`, the kinds in a fixed order, a kind with nothing left out.
  """
  @spec diff(map() | nil, map() | nil) :: [map()]
  def diff(before, now) do
    before = read(before)
    now = read(now)
    old = steps(before)
    new = steps(now)

    [
      steps_added: length(Map.keys(new) -- Map.keys(old)),
      steps_removed: length(Map.keys(old) -- Map.keys(new)),
      steps_changed: Enum.count(new, fn {id, step} -> old[id] && old[id] != step end),
      trigger_changed: count(before, now, ~w(triggers)),
      pipes_changed: count(before, now, ~w(pipes)),
      settings_changed: count(before, now, ~w(limits inputs metadata)),
      about_changed: count(before, now, ~w(meta))
    ]
    |> Enum.reject(fn {_kind, count} -> count == 0 end)
    |> Enum.map(fn {kind, count} -> %{kind: kind, count: count} end)
  end

  @doc """
  What `now` changed against `before` (two definitions, `before` nil for the first), by name: a
  list of `%{kind: kind, names: names}` in a fixed order, a kind with nothing left out. The steps
  are a person's own, by id (the steps `MishkaAutomation.Workflow.Draft.compile/2` makes are left
  out), and a step changed when it runs after another one of its group, or when anything but its place
  on the canvas did; the groups by key, their place left out; the pipes as a whole, the way they are
  drawn left out; the triggers; the limits and inputs (`settings_changed`); the name and description
  (`about_changed`). Steps and groups carry their names; the other kinds an empty list. The Publish
  window and Compare read it.

  What a save writes in other words and means the same is no change: a field left out and an empty
  one, the group a trigger starts in when it is the first anyway, the step `compile/2` enters it by. Nor
  is the level, which is the workflow's own and changes without a publish. With `built?: false`, `now`
  is a draft that does not build yet: it has none of the defaults a definition is filled with, so only
  what it says itself is compared.
  """
  @spec named(map() | nil, map() | nil, keyword()) :: [%{kind: atom(), names: [String.t()]}]
  def named(before, now, opts \\ []) do
    now = read(now)
    before = before |> read() |> said(now, Keyword.get(opts, :built?, true))
    old = own_steps(before)
    new = own_steps(now)

    [
      steps_added: names(new, Map.keys(new) -- Map.keys(old)),
      steps_removed: names(old, Map.keys(old) -- Map.keys(new)),
      steps_changed: names(new, changed_steps(old, new)),
      groups_changed: groups_changed(before, keyed(before, "groups"), keyed(now, "groups")),
      trigger_changed: flag(before, now, ~w(triggers)),
      pipes_changed: flag(before, now, ~w(pipes)),
      settings_changed: flag(before, now, ~w(limits inputs)),
      about_changed: flag(before, now, ~w(meta))
    ]
    |> Enum.reject(fn {_kind, names} -> names == [] end)
    |> Enum.map(fn
      {kind, :changed} -> %{kind: kind, names: []}
      {kind, names} -> %{kind: kind, names: names}
    end)
  end

  ## One way to say a thing

  defp read(nil), do: nil

  defp read(definition) do
    definition = filled(definition)
    first = Draft.start_group(definition["groups"] || [])

    definition
    |> each("triggers", &trigger(&1, first))
    |> each("groups", &Map.drop(&1, ~w(x y)))
    |> each("steps", &Map.delete(&1, "position"))
    |> each("pipes", &pipe/1)
    |> without("limits", ~w(level))
    |> without("metadata", ~w(placed pipe_ids))
  end

  # What is empty says nothing: the builder writes it, a template leaves it out.
  defp filled(value) when is_map(value) and not is_struct(value) do
    value
    |> Enum.map(fn {key, value} -> {to_string(key), filled(value)} end)
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp filled(value) when is_list(value), do: Enum.map(value, &filled/1)
  defp filled(value), do: value

  defp each(definition, key, fun) do
    case definition do
      %{^key => items} when is_list(items) -> Map.put(definition, key, Enum.map(items, fun))
      _none -> definition
    end
  end

  defp without(definition, key, dropped) do
    case Map.drop(definition[key] || %{}, dropped) do
      left when left == %{} -> Map.delete(definition, key)
      left -> Map.put(definition, key, left)
    end
  end

  # The main one has its key only once it is built.
  defp trigger(%{"key" => "trigger"} = trigger, first),
    do: trigger |> Map.delete("key") |> trigger(first)

  defp trigger(trigger, first),
    do: trigger |> Map.delete("entry") |> Map.put_new("group", first)

  defp pipe(%{"condition" => %{"value" => _asked}} = pipe), do: Map.drop(pipe, ~w(route tone))
  defp pipe(pipe), do: Map.drop(pipe, ~w(route tone condition))

  # Of `before` only what `now` says something of: a map's fields it has too, a list's items by their id
  # or else their place, those it does not have as they are.
  defp said(before, _now, true), do: before

  defp said(before, now, false) when is_map(before) and is_map(now),
    do: before |> Map.take(Map.keys(now)) |> Map.new(fn {k, v} -> {k, said(v, now[k], false)} end)

  defp said([%{} | _more] = before, [%{} | _others] = now, false) do
    by_id = now |> Enum.with_index() |> Map.new(fn {item, at} -> {id(item) || at, item} end)

    before
    |> Enum.with_index()
    |> Enum.map(fn {item, at} -> said(item, by_id[id(item) || at], false) end)
  end

  defp said(before, _now, false), do: before

  defp id(%{"from" => from, "to" => to}), do: {from, to}
  defp id(item), do: item["id"] || item["key"]

  ## The differences

  defp own_steps(definition) do
    definition
    |> list("steps")
    |> Enum.reject(&Draft.made?/1)
    |> indexed("id")
  end

  defp keyed(definition, list), do: definition |> list(list) |> indexed("key")

  defp indexed(items, key) do
    items
    |> Enum.with_index()
    |> Map.new(fn {item, at} -> {item[key], {at, item}} end)
  end

  defp changed_steps(old, new) do
    both = Enum.filter(Map.keys(new), &is_map_key(old, &1))
    was = after_which(old, both)
    is = after_which(new, both)
    Enum.filter(both, &(data(old[&1]) != data(new[&1]) or was[&1] != is[&1]))
  end

  # The step each of `ids` runs after in its group, those left out that only one side has.
  defp after_which(steps, ids) do
    ids
    |> Enum.sort_by(&elem(steps[&1], 0))
    |> Enum.group_by(&data(steps[&1])["group"])
    |> Enum.flat_map(fn {_group, ids} -> Enum.zip(ids, [nil | ids]) end)
    |> Map.new()
  end

  defp names(by_id, ids) do
    ids
    |> Enum.map(&by_id[&1])
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {_at, item} -> item["name"] || item["id"] || item["key"] end)
  end

  defp groups_changed(nil, _old, _new), do: []

  defp groups_changed(_before, old, new) do
    keys = Enum.uniq(Map.keys(new) ++ Map.keys(old))
    changed = Enum.filter(keys, &(data(old[&1]) != data(new[&1])))
    names(Map.merge(old, new), changed)
  end

  defp data(nil), do: nil
  defp data({_at, item}), do: item

  defp count(before, now, keys), do: if(flag(before, now, keys) == [], do: 0, else: 1)

  defp flag(nil, _now, _keys), do: []

  defp flag(before, now, keys),
    do: if(Enum.any?(keys, &(before[&1] != now[&1])), do: :changed, else: [])

  defp steps(definition) do
    definition
    |> list("steps")
    |> Map.new(&{&1["id"], Map.take(&1, ~w(name type settings group))})
  end

  defp list(%{} = map, key), do: Map.get(map, key, [])
  defp list(nil, _key), do: []
end
