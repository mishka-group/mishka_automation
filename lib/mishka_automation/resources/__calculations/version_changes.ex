# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.VersionChanges do
  @moduledoc """
  What a `MishkaAutomation.Version` changed against the one before it, as the chips of a version
  card say (#56): steps added, removed and changed (by their id: a new name, type, settings or
  group), the triggers, and the pipes. The first version has every step added. The versions before
  are read in one query for every version being loaded, and a draft is compared the same way
  with `diff/2`.
  """

  use Ash.Resource.Calculation

  require Ash.Query

  alias MishkaAutomation.Helpers.Value

  @impl true
  def load(_query, _opts, _context), do: [:workflow_id, :number, :definition]

  @impl true
  def calculate(versions, _opts, context) do
    before = before(versions, context)

    Enum.map(versions, fn version ->
      diff(Map.get(before, {version.workflow_id, version.number - 1}), version.definition)
    end)
  end

  defp before(versions, context) do
    pairs = Enum.map(versions, &{&1.workflow_id, &1.number - 1})
    workflow_ids = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    numbers = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    MishkaAutomation.Version
    |> Ash.Query.filter(workflow_id in ^workflow_ids and number in ^numbers)
    |> Ash.Query.select([:workflow_id, :number, :definition])
    |> Ash.read!(authorize?: false, tenant: context.tenant)
    |> Map.new(&{{&1.workflow_id, &1.number}, &1.definition})
  end

  @doc """
  What `now` changed against `before` (two definitions or drafts, `before` nil for the first): a
  list of `%{kind: kind, count: n}`, the kinds in a fixed order, a kind with nothing left out.
  """
  @spec diff(map() | nil, map() | nil) :: [map()]
  def diff(before, now) do
    old = steps(before)
    new = steps(now)
    kept = Map.keys(old) -- (Map.keys(old) -- Map.keys(new))

    [
      steps_added: length(Map.keys(new) -- Map.keys(old)),
      steps_removed: length(Map.keys(old) -- Map.keys(new)),
      steps_changed: Enum.count(kept, &(old[&1] != new[&1])),
      trigger_changed:
        if(before && field(before, "triggers") != field(now, "triggers"), do: 1, else: 0),
      pipes_changed:
        if(before && length(list(before, "pipes")) != length(list(now, "pipes")), do: 1, else: 0),
      settings_changed: changed(before, now, ~w(limits metadata)),
      about_changed: changed(before, now, ~w(meta))
    ]
    |> Enum.reject(fn {_kind, count} -> count == 0 end)
    |> Enum.map(fn {kind, count} -> %{kind: kind, count: count} end)
  end

  @doc """
  What `now` changed against `before` (two definitions, `before` nil for the first), by name: a
  list of `%{kind: kind, names: names}` in a fixed order, a kind with nothing left out. The steps
  are a person's own, by id (the steps `MishkaAutomation.Workflow.Draft.compile/2` makes are left
  out), and a step changed when anything but its place on the canvas did; the groups by key, their
  place left out; the pipes as a whole, the way they are drawn left out; the triggers; the limits
  and inputs (`settings_changed`); the name and description (`about_changed`). Steps and groups
  carry their names; the other kinds an empty list. The Publish window and Compare read it.
  """
  @spec named(map() | nil, map() | nil) :: [%{kind: atom(), names: [String.t()]}]
  def named(before, now) do
    old = own_steps(before)
    new = own_steps(now)
    old_groups = keyed(before, "groups", "key", ~w(x y))
    new_groups = keyed(now, "groups", "key", ~w(x y))

    [
      steps_added: names(new, Map.keys(new) -- Map.keys(old)),
      steps_removed: names(old, Map.keys(old) -- Map.keys(new)),
      steps_changed: names(new, Enum.filter(Map.keys(new), &(old[&1] && old[&1] != new[&1]))),
      groups_changed: groups_changed(before, old_groups, new_groups),
      trigger_changed: flag(before, now, ~w(triggers)),
      pipes_changed: flag(drawn(before), drawn(now), ~w(pipes)),
      settings_changed: flag(before, now, ~w(limits inputs)),
      about_changed: flag(before, now, ~w(meta))
    ]
    |> Enum.reject(fn {_kind, names} -> names == [] end)
    |> Enum.map(fn
      {kind, :changed} -> %{kind: kind, names: []}
      {kind, names} -> %{kind: kind, names: names}
    end)
  end

  defp own_steps(definition) do
    definition
    |> list("steps")
    |> Enum.map(&Value.string_keys/1)
    |> Enum.reject(&MishkaAutomation.Workflow.Draft.made?/1)
    |> Enum.with_index()
    |> Map.new(fn {step, at} -> {step["id"], {at, Map.drop(step, ["position"])}} end)
  end

  defp keyed(definition, list, key, dropped) do
    definition
    |> list(list)
    |> Enum.map(&Value.string_keys/1)
    |> Enum.with_index()
    |> Map.new(fn {item, at} -> {item[key], {at, Map.drop(item, dropped)}} end)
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

  defp drawn(nil), do: nil

  defp drawn(definition) do
    pipes =
      Enum.map(list(definition, "pipes"), &(&1 |> Value.string_keys() |> Map.delete("route")))

    %{"pipes" => pipes}
  end

  defp flag(nil, _now, _keys), do: []

  defp flag(before, now, keys),
    do: if(Enum.any?(keys, &(field(before, &1) != field(now, &1))), do: :changed, else: [])

  defp changed(nil, _now, _keys), do: 0

  defp changed(before, now, keys),
    do: if(Enum.any?(keys, &(field(before, &1) != field(now, &1))), do: 1, else: 0)

  defp steps(nil), do: %{}

  defp steps(definition) do
    definition
    |> list("steps")
    |> Map.new(&{field(&1, "id"), Map.take(Value.string_keys(&1), ~w(name type settings group))})
  end

  defp list(map, key) do
    case field(map, key) do
      list when is_list(list) -> list
      _none -> []
    end
  end

  defp field(nil, _key), do: nil
  defp field(map, key), do: Map.get(map, key) || Map.get(map, String.to_existing_atom(key))
end
