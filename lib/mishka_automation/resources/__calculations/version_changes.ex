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

  defp changed(nil, _now, _keys), do: 0

  defp changed(before, now, keys),
    do: if(Enum.any?(keys, &(field(before, &1) != field(now, &1))), do: 1, else: 0)

  defp steps(nil), do: %{}

  defp steps(definition) do
    definition
    |> list("steps")
    |> Map.new(&{field(&1, "id"), Map.take(stringified(&1), ~w(name type settings group))})
  end

  defp list(map, key) do
    case field(map, key) do
      list when is_list(list) -> list
      _none -> []
    end
  end

  defp field(nil, _key), do: nil
  defp field(map, key), do: Map.get(map, key) || Map.get(map, String.to_existing_atom(key))

  defp stringified(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)
end
