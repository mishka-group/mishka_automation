# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Room do
  @moduledoc """
  Where the groups an agent adds land on the canvas. An agent says what a group is and what leads
  into it, never a place, and a group with no place is drawn on the stage's corner, on top of the
  one that is there. `places/2` answers the `place` ops that go after its ops:

    * a canvas as Tidy up leaves it stays tidy: every group goes where Tidy up puts it now
      (`MishkaCmsBuilder.Graph.Layout.tidy/2`);
    * on one a person arranged, each of their groups keeps its place. A new one goes under the
      group its pipe comes from, beside the ones that come from it too, or under the last group
      when nothing leads into it, always where it touches no other.

  A group inside another has its place in that group.
  """

  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.Graph.Layout
  alias MishkaCmsBuilder.Graph.Scene

  @gap 40

  @doc """
  The `place` ops for `later`, the graph an agent's ops left of `before`: none when they added no
  group on the stage.
  """
  @spec places(Graph.t(), Graph.t()) :: [map()]
  def places(%Graph{} = before, %Graph{} = later) do
    known = MapSet.new(before.containers, & &1.id)
    options = Scene.options(WorkflowKind)

    case later |> Graph.top() |> Enum.reject(&(&1.id in known)) do
      [] ->
        []

      new ->
        case spots(Layout.tidy(before, options)) == spots(before) do
          true -> tidied(later, options)
          false -> landed(new, later, options)
        end
    end
  end

  defp spots(graph), do: graph |> Graph.top() |> Map.new(&{&1.id, {&1.x, &1.y}})

  defp tidied(later, options) do
    now = spots(later)

    for {id, {x, y} = spot} <- later |> Layout.tidy(options) |> spots() |> Enum.sort(),
        now[id] != spot,
        do: place(id, x, y)
  end

  defp place(id, x, y), do: %{"kind" => "place", "id" => id, "x" => x, "y" => y}

  defp landed(new, later, options) do
    ids = MapSet.new(new, & &1.id)
    stage = %{later | containers: Enum.reject(later.containers, &(&1.id in ids))}
    land(new, stage, sources(later), options)
  end

  defp land([], _stage, _sources, _options), do: []

  # A group whose source has its place goes first, so a chain of new groups runs on down.
  defp land(new, stage, sources, options) do
    there = MapSet.new(stage.containers, & &1.id)
    source = &Enum.find(Map.get(sources, &1.id, []), fn id -> id in there end)
    group = Enum.find(new, hd(new), source)
    at = at(source.(group), stage, sources, options)
    {x, y} = Layout.land(stage, %{}, Keyword.put(options, :at, at))
    stage = %{stage | containers: stage.containers ++ [%{group | x: x, y: y}]}

    # With its own height it may need another place than an empty group.
    {x, y} =
      case Layout.settle(stage, [group.id], options) do
        [%{x: x, y: y} | _none] -> {x, y}
        [] -> {x, y}
      end

    containers =
      Enum.map(stage.containers, &if(&1.id == group.id, do: %{&1 | x: x, y: y}, else: &1))

    rest = List.delete(new, group)
    [place(group.id, x, y) | land(rest, %{stage | containers: containers}, sources, options)]
  end

  # Nothing leads into it: `land/3` puts it under the last one.
  defp at(nil, _stage, _sources, _options), do: nil

  defp at(source, stage, sources, options) do
    boxes = Layout.boxes(stage, options)
    from = boxes[source]
    under = from.y + from.h

    beside =
      for {id, froms} <- sources,
          source in froms,
          %{y: y} = box when y >= under <- [boxes[id]],
          do: box

    case Enum.max_by(beside, & &1.x, fn -> nil end) do
      nil -> {from.x, under + 2 * @gap}
      last -> {last.x + last.w + @gap, last.y}
    end
  end

  # The groups on the stage a pipe leads from, by the group on the stage it leads into.
  defp sources(graph) do
    parents = Map.new(graph.containers, &{&1.id, &1.parent})
    homes = Map.new(graph.nodes, &{&1.id, &1.container})
    top = &outermost(Map.get(homes, &1, &1), parents)

    graph.edges
    |> Enum.map(&{top.(&1.to), top.(&1.from)})
    |> Enum.reject(fn {to, from} -> to == from end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp outermost(id, parents) do
    case parents[id] do
      nil -> id
      parent -> outermost(parent, parents)
    end
  end
end
