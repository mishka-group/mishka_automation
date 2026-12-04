# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Audit do
  @moduledoc """
  The workflow editor's Audit (`MishkaAutomationWeb.Builder.WorkflowKind`): the findings its
  document's `problems/2` answers (`MishkaAutomationWeb.Builder.Document`), in the shape the
  builder's Audit panel reads.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomationWeb.Builder.Document

  @doc """
  Every finding of the workflow `document` (the builder's plain maps): what the draft's own check
  refuses, pinned to the step, group or pipe it is about, then what stops a publish
  (`MishkaAutomation.Builder.Publishing.findings/2`). Each is a
  `MishkaCmsCore.Builder.Kind.Document` problem.
  """
  @spec findings(map(), map()) :: [map()]
  def findings(document, ctx) do
    draft = Document.to_draft(document)

    found =
      draft
      |> DraftChange.problems()
      |> pinned(document)

    found ++ MishkaAutomation.Builder.Publishing.findings(draft, ctx)
  end

  @doc """
  The draft's own problems (`MishkaAutomation.Resources.Changes.Draft.problems/1`, string or atom
  keys) as findings pinned to the step, group or pipe of `document` each names, an `:error` each.
  """
  @spec pinned([map()], map()) :: [map()]
  def pinned(problems, document) do
    names = Map.new(document.containers, &{field(&1, :id), field(&1, :label)})
    steps = Map.new(document.nodes, &{field(&1, :id), field(&1, :label)})

    pipes =
      document.edges
      |> Enum.map(&field(&1, :id))
      |> Enum.with_index(1)
      |> Map.new(fn {id, n} -> {n, id} end)

    Enum.map(problems, fn problem ->
      problem = stringified(problem)

      %{message: problem["message"], level: :error}
      |> pin(problem, %{names: names, steps: steps, pipes: pipes})
    end)
  end

  defp pin(found, %{"step" => step} = problem, %{steps: steps}) when is_binary(step) do
    found
    |> Map.put(:node, step)
    |> named(problem, Map.get(steps, step) || step)
  end

  defp pin(found, %{"pipe" => _n, "group" => group}, _at) when is_binary(group),
    do: Map.put(found, :container, group)

  defp pin(found, %{"pipe" => n}, %{pipes: pipes}) when is_map_key(pipes, n),
    do: Map.put(found, :edge, pipes[n])

  defp pin(found, %{"group" => group}, %{names: names}) when is_binary(group) do
    name = Map.get(names, group, group)

    found
    |> Map.put(:container, group)
    |> Map.put(:message, gettext("%{group}: %{message}", group: name, message: found.message))
  end

  defp pin(found, _problem, _at), do: found

  defp named(found, %{"field" => field}, name) when field not in ~w(steps groups pipes),
    do:
      Map.put(found, :message, gettext("%{step}: %{message}", step: name, message: found.message))

  defp named(found, _problem, _name), do: found

  defp field(%{} = item, key), do: Map.get(item, key) || Map.get(item, Atom.to_string(key))

  defp stringified(map) when is_map(map),
    do: Map.new(map, fn {key, value} -> {to_string(key), value} end)
end
