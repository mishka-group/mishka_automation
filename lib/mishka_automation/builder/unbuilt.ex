# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Unbuilt do
  @moduledoc """
  What of a draft that does not build is unlike its live version, where the draft alone cannot say: a
  field it leaves out is a default nobody typed, or one a person emptied.

  `settled/4` puts parts of the draft into the draft the version was made of and builds that: a part
  that still makes the very version differs in nothing a run meets. All are tried at once first, so a
  draft whose parts all do costs one build; else the halves are, so one emptied field among many steps
  costs a few.
  """

  alias MishkaAutomation.Resources.Calculations.VersionChanges

  @lists %{"steps" => "id", "groups" => "key"}
  @others ~w(triggers pipes inputs limits knowledge metadata meta)

  @doc """
  `draft` with every part that makes no other version written as `live` has it, the draft its live version
  was made of (`MishkaAutomation.Workflow.Draft.of/1`): what still differs is what a person changed.
  With `:values` the same is asked of every value of a part that differs: a default that is left out,
  a space at the end of a text. `build` builds a draft as a publish would. When `live` makes another
  version today, as one with a step whose type is gone, building tells nothing apart, and the draft
  stays as it is.
  """
  @spec settled(map(), map(), (map() -> {:ok, map()} | :error), :parts | :values) :: map()
  def settled(draft, live, build, depth) do
    case build.(live) do
      {:ok, built} -> settle(draft, live, makes(VersionChanges.mark(built), build), depth)
      :error -> draft
    end
  end

  defp settle(draft, live, makes?, depth) do
    parts = parts(draft, live)

    unlike =
      unlike(parts, fn parts -> parts |> Enum.reduce(live, &put(&2, &1, draft)) |> makes?.() end)

    draft = Enum.reduce(parts -- unlike, draft, &put(&2, &1, live))

    case depth do
      :parts -> draft
      :values -> Enum.reduce(unlike, draft, &settle_values(&1, &2, live, makes?))
    end
  end

  defp settle_values(part, draft, live, makes?) do
    {kept, item} = {taken(live, part), taken(draft, part)}
    paths = differing(kept, item, [])
    same? = fn paths -> live |> placed(part, written(kept, item, paths)) |> makes?.() end
    placed(draft, part, written(item, kept, paths -- unlike(paths, same?)))
  end

  defp makes(mark, build) do
    fn draft ->
      case build.(draft) do
        {:ok, built} -> VersionChanges.mark(built) == mark
        :error -> false
      end
    end
  end

  defp parts(draft, live) do
    listed =
      for {list, key} <- @lists,
          %{^key => id} = item <- List.wrap(draft[list]),
          kept = taken(live, {list, id}),
          kept != nil and kept != item,
          do: {list, id}

    listed ++ Enum.filter(@others, &(draft[&1] != live[&1]))
  end

  # Those of `parts` that are unlike, by halves.
  defp unlike([], _same?), do: []

  defp unlike(parts, same?) do
    case {same?.(parts), parts} do
      {true, _parts} ->
        []

      {false, [_one]} ->
        parts

      {false, _some} ->
        {left, right} = Enum.split(parts, div(length(parts), 2))
        unlike(left, same?) ++ unlike(right, same?)
    end
  end

  # The paths of the values that differ, a map's by its names and a list's of as many maps by its places.
  defp differing(same, same, _path), do: []

  defp differing(%{} = kept, %{} = item, path) do
    for key <- Enum.uniq(Map.keys(kept) ++ Map.keys(item)),
        found <- differing(kept[key], item[key], [Access.key(key) | path]),
        do: found
  end

  defp differing([%{} | _more] = kept, [%{} | _others] = item, path)
       when length(kept) == length(item) do
    for {{was, is}, at} <- kept |> Enum.zip(item) |> Enum.with_index(),
        found <- differing(was, is, [Access.at(at) | path]),
        do: found
  end

  defp differing(_kept, _item, path), do: [Enum.reverse(path)]

  # `item` with the values at `paths` as `from` has them; one it has not is left out.
  defp written(_item, from, [[]]), do: from

  defp written(item, from, paths) do
    Enum.reduce(paths, item, fn path, item ->
      case get_in(from, path) do
        nil -> item |> pop_in(path) |> elem(1)
        value -> put_in(item, path, value)
      end
    end)
  end

  # `of` with `part` as `draft` has it.
  defp put(of, part, draft), do: placed(of, part, taken(draft, part))

  defp taken(draft, {list, id}),
    do: Enum.find(List.wrap(draft[list]), &(&1[@lists[list]] == id))

  defp taken(draft, part), do: draft[part]

  defp placed(draft, {list, id}, item) do
    Map.update!(draft, list, fn items ->
      Enum.map(items, &if(&1[@lists[list]] == id, do: item, else: &1))
    end)
  end

  defp placed(draft, part, nil), do: Map.delete(draft, part)
  defp placed(draft, part, value), do: Map.put(draft, part, value)
end
