# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.AnswerFix.Reads do
  @moduledoc """
  Whether a change of a workflow's draft is only another way to read the answer of one step
  (`MishkaAutomation.Builder.AnswerFix`), read from the draft before it and after it and never from what
  a model says of it.

  | A change of | is reading |
  |---|---|
  | a Transform or a Lua script step | its settings and code, a new one, one that goes, its place |
  | any other step, a pipe's condition, what a group goes over | only when nothing but the field after `steps.<the step>.output` differs, or after `item` in a group that goes over that answer |
  | a step's name or note, where a part stands on the canvas | yes |
  | a step's checks, its Guard, the order of the steps that do more than read | no |
  | a start, the inputs, a limit, a new pipe or group, one that goes | no |

  What is not reading may well be right. It is told to the person apart, and takes a yes of its own.
  """

  alias MishkaAutomation.{Plugins, Shapes}
  alias MishkaAutomation.StepType.{Script, Transform}
  alias MishkaAutomation.Workflow.Definition

  @own [Transform, Script]
  @read_only ~w(settings name note group timeout_seconds retry)
  @look ~w(name note x y label tone route)

  @doc "Whether the draft `after_it` differs from `before` only in how the answer of `step` is read."
  @spec only?(map(), map(), String.t()) :: boolean()
  def only?(before, after_it, step) do
    seen = &seen(&1, step)
    seen.(before) == seen.(after_it)
  end

  # The draft without what a change of reading may change: two drafts that look the same through it
  # do the same.
  defp seen(draft, step) do
    over = over(draft["groups"] || [], step)
    steps = draft["steps"] || []

    draft
    |> Map.drop(["metadata", "groups", "steps", "pipes"])
    |> Map.merge(%{
      "groups" => for(group <- draft["groups"] || [], do: group |> look() |> read(step, false)),
      "pipes" => for(pipe <- draft["pipes"] || [], do: pipe |> look() |> read(step, false)),
      "steps" =>
        for(
          one <- steps,
          not own?(one),
          do: one |> whole() |> look() |> read(step, one["group"] in over)
        ),
      "read" => for(one <- steps, own?(one), kept = held(one), kept != %{}, do: {one["id"], kept})
    })
  end

  # The settings with their defaults: a new setup often leaves out what the old one wrote down.
  defp whole(step) do
    case Definition.build_step(step) do
      {:ok, %{settings: settings}} -> Map.put(step, "settings", Shapes.to_data(settings))
      {:error, _not_ready} -> step
    end
  end

  defp look(part), do: Map.drop(part, @look)

  defp own?(%{"type" => type}), do: type in Enum.map(@own, &Plugins.key/1)

  # What of a step that only reads is not reading: its checks, its Guard, its answer in the sandbox.
  defp held(step), do: step |> Map.drop(["id", "type" | @read_only]) |> Map.reject(&empty?/1)

  defp empty?({_key, value}), do: value in [nil, [], %{}]

  # The groups that go over the answer, and those inside them.
  defp over(groups, step) do
    parents = Map.new(groups, &{&1["key"], &1["parent"]})
    first = for group <- groups, reads?(group["rules"], step), do: group["key"]
    for {key, _parent} <- parents, inside?(key, parents, first), do: key
  end

  defp inside?(nil, _parents, _first), do: false

  defp inside?(key, parents, first),
    do: key in first or inside?(parents[key], Map.delete(parents, key), first)

  defp reads?(%{} = map, step), do: Enum.any?(map, fn {_key, value} -> reads?(value, step) end)
  defp reads?(list, step) when is_list(list), do: Enum.any?(list, &reads?(&1, step))
  defp reads?(text, step) when is_binary(text), do: text =~ "steps.#{step}.output"
  defp reads?(_other, _step), do: false

  # Every path into the answer cut at the answer.
  defp read(%{} = map, step, over?),
    do: Map.new(map, fn {key, value} -> {key, read(value, step, over?)} end)

  defp read(list, step, over?) when is_list(list), do: Enum.map(list, &read(&1, step, over?))

  defp read(text, step, over?) when is_binary(text) do
    text =
      Regex.replace(
        ~r/(?<![\w.])steps\.([\w-]+)\.output((?:\.[\p{L}\p{N}_-]+|\[[^\]\s]*\])+)/u,
        text,
        &cut(&1, &2, &3, step)
      )

    if over?,
      do: Regex.replace(~r/(?<![\w.])item(?:\.[\p{L}\p{N}_-]+|\[[^\]\s]*\])+/u, text, "item"),
      else: text
  end

  defp read(other, _step, _over?), do: other

  # What an answer of a web address has beside its body.
  @beside [".status", ".headers"]

  defp cut(_whole, step, path, step) do
    output = "steps.#{step}.output"

    cond do
      String.starts_with?(path, @beside) -> output <> path
      String.starts_with?(path, ".body") -> output <> ".body"
      String.starts_with?(path, ".result") -> output <> ".result"
      true -> output
    end
  end

  defp cut(whole, _another, _path, _step), do: whole
end
