# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.EndedOn do
  @moduledoc """
  What a cursor's data keeps of an end that nothing else would say (#266): a step that ended on an
  outcome that did not go well, or on one that left the steps after it not run, with no edge for it.

  | Key | On | Holds |
  |---|---|---|
  | `ended_on` | the cursor that ended so | the outcome |
  | `branch_ended_on` | a branch that ended, or a chunk with such items | its mark, for its join |
  | `branches_ended_on` | the cursor that opened a group | per join step, the group's mark |

  A mark is `%{"count" => n, "first" => [%{"key" => key, "step" => step_id, "outcome" => outcome}]}`,
  by the branches' keys (a step's id, or an item's index); a group's has its `"total"` too. `first`
  holds every branch of a together group, which a draft bounds, and the first three items of a
  for-each. A branch whose own group has a mark is counted once, with the first end in it.
  """

  alias MishkaAutomation.{Plugins, StepType}

  @branch "branch_ended_on"
  @branches "branches_ended_on"
  @shown 3

  @doc """
  Whether the step `id` of a cursor's `state` ends it unseen on `outcome`, which no edge takes. An
  edge to the join of its own group loses nothing when it is not taken: the join comes either way.
  A good outcome the step says a run may end on (`ends_on`) is an end on purpose, never an unseen one.
  """
  @spec unseen?(map(), String.t(), String.t()) :: boolean()
  def unseen?(%{steps: steps, edges: edges}, id, outcome) do
    step = steps[id]

    case Plugins.fetch(:step_types, step["type"]) do
      {:ok, module} ->
        followed =
          for edge <- edges, edge.from == id, steps[edge.to]["type"] != "join", do: edge.on

        outcome in StepType.failures(Plugins.values(module)) or
          outcome in StepType.unfollowed(module, step["settings"], followed, step["ends_on"])

      :error ->
        false
    end
  end

  @doc "The branch's `data` with its own mark, when it, or a group in it, ended so at `step_id`."
  @spec branch(map(), String.t(), String.t()) :: map()
  def branch(%{"ended_on" => outcome} = data, key, step_id),
    do: items(data, [%{"key" => key, "step" => step_id, "outcome" => outcome}])

  def branch(%{@branches => marks} = data, key, _step_id) do
    [%{"first" => [end_in_it | _more]} | _others] = Map.values(marks)
    items(data, [%{end_in_it | "key" => key}])
  end

  def branch(data, _key, _step_id), do: data

  @doc "The chunk's `data` with the mark of its items that ended so, each an entry of `first`."
  @spec items(map(), [map()]) :: map()
  def items(data, []), do: data

  def items(data, ends),
    do: Map.put(data, @branch, %{"count" => length(ends), "first" => Enum.take(ends, @shown)})

  @doc """
  The opening cursor's `data` with the mark of the group its step `join_id` joins, out of its
  branches' `marks`, in their order, of `total`, or without one when no branch ended so.
  """
  @spec group(map(), String.t(), [map()], pos_integer(), :all | :first) :: map()
  def group(data, join_id, [], _total, _kept), do: clear(data, join_id)

  def group(data, join_id, marks, total, kept) do
    data
    |> Map.put_new(@branches, %{})
    |> put_in([@branches, join_id], mark(marks, total, kept))
  end

  defp mark(marks, total, kept) do
    ends = Enum.flat_map(marks, & &1["first"])

    %{
      "count" => Enum.sum_by(marks, & &1["count"]),
      "total" => total,
      "first" => first(ends, kept)
    }
  end

  defp first(ends, :all), do: ends

  defp first(ends, :first), do: Enum.take(ends, @shown)

  @doc "The cursor's `data` with no mark for the group `join_id` joins: it failed, or runs again."
  @spec clear(map(), String.t()) :: map()
  def clear(%{@branches => marks} = data, join_id) do
    case Map.delete(marks, join_id) do
      none when none == %{} -> Map.delete(data, @branches)
      left -> %{data | @branches => left}
    end
  end

  def clear(data, _join_id), do: data

  @doc "The marks of `data` a cursor that keeps the steps `ids` starts with, as data to merge."
  @spec kept(map(), [String.t()]) :: map()
  def kept(%{@branches => marks}, ids) do
    case Map.take(marks, ids) do
      none when none == %{} -> %{}
      left -> %{@branches => left}
    end
  end

  def kept(_data, _ids), do: %{}

  @doc "Whether `data` says its cursor, or a branch of one of its groups, ended so."
  @spec any?(map()) :: boolean()
  def any?(data), do: is_map_key(data, "ended_on") or is_map_key(data, @branches)
end
