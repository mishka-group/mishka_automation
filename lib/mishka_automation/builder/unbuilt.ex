# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Unbuilt do
  @moduledoc """
  Which parts of a draft that does not build are unlike its live version, where the draft alone cannot
  say: a field it leaves out is a default nobody typed, or one a person emptied.

  `changed/3` puts parts of the draft into the draft the version was made of and builds that: a part
  that still makes the very version leaves out defaults only. All are tried at once first, so a draft
  whose parts all do costs one build; else the halves are, so one emptied field among many steps costs
  a few.
  """

  alias MishkaAutomation.Resources.Calculations.VersionChanges
  alias MishkaAutomation.Workflow.Draft

  @lists %{"steps" => "id", "groups" => "key"}
  @others ~w(triggers pipes inputs limits knowledge metadata meta)

  @typedoc "A step by its id, a group by its key, or another part of a draft by its name."
  @type part :: {String.t(), String.t()} | String.t()

  @doc """
  The parts of `draft` that are unlike `live`, the definition of its live version, as
  `MishkaAutomation.Resources.Calculations.VersionChanges.named/3` takes them (`whole`). `build` builds a
  draft as a publish would. When the version's own draft makes another version today, as one with a
  step whose type is gone, building tells nothing apart, so every part that differs at all is one.
  """
  @spec changed(map(), map(), (map() -> {:ok, map()} | :error)) :: [part()]
  def changed(draft, live, build) do
    of = Draft.of(live)
    mark = VersionChanges.mark(live)

    same? = fn parts ->
      case parts |> Enum.reduce(of, &put(&2, &1, draft)) |> build.() do
        {:ok, built} -> VersionChanges.mark(built) == mark
        :error -> false
      end
    end

    parts = parts(draft, of)
    if parts != [] and same?.([]), do: unlike(parts, same?), else: parts
  end

  defp parts(draft, of) do
    listed =
      for {list, key} <- @lists,
          %{^key => id} = item <- List.wrap(draft[list]),
          kept = find(of, list, id),
          kept != nil and kept != item,
          do: {list, id}

    listed ++ Enum.filter(@others, &(draft[&1] != of[&1]))
  end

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

  defp put(of, {list, id}, draft) do
    item = find(draft, list, id)
    key = @lists[list]

    Map.update!(of, list, fn items ->
      Enum.map(items, &if(&1[key] == id, do: item, else: &1))
    end)
  end

  defp put(of, part, draft) do
    case draft do
      %{^part => value} -> Map.put(of, part, value)
      _left_out -> Map.delete(of, part)
    end
  end

  defp find(draft, list, id), do: Enum.find(List.wrap(draft[list]), &(&1[@lists[list]] == id))
end
