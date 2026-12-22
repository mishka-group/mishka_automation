# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Ways do
  @moduledoc """
  Which steps a run will surely reach, read from a built definition before anything runs (#318).

      Ways.surely(definition, "trigger")
      #=> ["ask", "fetch", "post", "write"]

  A run goes on along a step's good outcomes; what a step does when it fails or is refused
  (`MishkaAutomation.StepType.failures/1`) is no way of its own, and neither is an answer of a person
  that no pipe follows. So a step is surely reached when every way from the start passes it:

    * a condition, a choice and a pipe with a rule split the run in two ways, and only what stands on
      both is sure;
    * the steps of a together group all run, so each is sure when its group is;
    * the steps of a group that runs once for each item are not: its list may be empty.

  **A way that only ends the run** is left out once the other way asks a model: "the page has no
  words: write a line in the log" does nothing (`MishkaAutomation.Trust.Gate.kind/1` is nil for each of its
  steps), so every run that pays a model still comes to the steps after it, and those are sure too.
  Without a model on the way such a split is a split like any other.
  """

  alias MishkaAutomation.{Plugins, StepType}
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.Definition

  @models [:ai, :agent]

  @doc """
  The ids of the steps a run of `definition` from the start `key` (`nil` is the main one's) will
  surely reach, in no order, see the moduledoc. None when there is no such start. No query.
  """
  @spec surely(Definition.t(), String.t() | nil) :: [String.t()]
  def surely(definition, key) do
    case Definition.start(definition, key) do
      nil -> []
      %{id: entry} -> sure(definition, entry)
    end
  end

  defp sure(%{steps: steps, edges: edges} = definition, entry) do
    from = Enum.group_by(edges, & &1.from)
    known = Map.new(steps, &{&1.id, info(&1)})
    ways = Map.new(steps, &{&1.id, ways(&1, known[&1.id], from[&1.id] || [])})

    ways
    |> passed(entry)
    |> MapSet.union(paid(ways, known, entry))
    |> MapSet.difference(Definition.item_steps(definition))
    |> MapSet.to_list()
  end

  defp info(step) do
    info =
      case Plugins.fetch(:step_types, step.type) do
        {:ok, module} -> %{module: module, values: Plugins.values(module)}
        :error -> %{module: nil, values: nil}
      end

    Map.put(info, :idle?, step |> Gate.facts(info.values) |> Gate.kind() |> is_nil())
  end

  # The ways out of a step: one for each of its good outcomes, and in it the steps that all start
  # then (more than one after a `fan_out` only); `[]` is the end of the run. A loop's way back and the
  # step its last round goes to are two ways.
  defp ways(_step, %{module: nil}, edges), do: [Enum.map(edges, & &1.to)]

  defp ways(step, %{module: module, values: values}, edges) do
    good = StepType.outcomes(module, step.settings) -- StepType.failures(values)
    by_outcome = Enum.group_by(edges, & &1.on)

    ways =
      for outcome <- good, way <- [by_outcome[outcome] || []], do: Enum.map(way, & &1.to)

    ends = for %{exhausted_to: to} when is_binary(to) <- edges, do: [to]

    case {values.kind, Enum.reject(ways, &(&1 == []))} do
      {_kind, []} -> [[]]
      {:human, followed} -> followed ++ ends
      _not_a_person -> ways ++ ends
    end
  end

  # What every way from `entry` passes: the largest answer that holds for each step at once, so a
  # loop, which ends some day, is no way of its own.
  defp passed(ways, entry) do
    all = ways |> Map.keys() |> MapSet.new()

    ways
    |> settled(Map.new(ways, fn {id, _ways} -> {id, all} end))
    |> Map.get(entry, MapSet.new())
  end

  defp settled(ways, found) do
    next =
      Map.new(ways, fn {id, ways} ->
        {id,
         ways
         |> Enum.map(&all_of(&1, found))
         |> Enum.reduce(&MapSet.intersection/2)
         |> MapSet.put(id)}
      end)

    if next == found, do: found, else: settled(ways, next)
  end

  defp all_of(targets, found),
    do: Enum.reduce(targets, MapSet.new(), &MapSet.union(&2, Map.get(found, &1, MapSet.new())))

  # What a run that asks a model passes: the ways that only end the run left out.
  defp paid(ways, known, entry) do
    working = Map.new(ways, fn {id, ways_out} -> {id, working(ways_out, ways, known)} end)
    pairs = for {from, ways_out} <- ways, way <- ways_out, to <- way, do: {from, to}
    reached = Definition.reach(pairs, [entry])

    models =
      for {id, %{values: %{kind: kind}}} when kind in @models <- known,
          MapSet.member?(reached, id),
          do: id

    working |> passed(entry) |> MapSet.intersection(Definition.reach(pairs, models))
  end

  defp working(ways_out, ways, known) do
    case Enum.reject(ways_out, &idle?(&1, ways, known)) do
      [] -> ways_out
      working -> working
    end
  end

  defp idle?(way, ways, known) do
    pairs = for {from, ways_out} <- ways, next <- ways_out, to <- next, do: {from, to}
    pairs |> Definition.reach(way) |> Enum.all?(&known[&1].idle?)
  end
end
