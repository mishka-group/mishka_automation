# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Circle do
  @moduledoc """
  The "Run another workflow" steps of a draft that lead back to its own workflow: straight, or through
  the live versions of the workflows they run. The builder's Audit names them
  (`MishkaAutomationWeb.Builder.Audit`, `called_circle`).

  Such a workflow may be meant so, with a condition that ends it, so it holds no publish. One that never
  ends is stopped by the site's own limit, "Workflows that start each other"
  (`MishkaAutomation.Engine.Origin.limit/1`), and the walk goes no further than that: one query for
  each hop, none for a draft that runs no other workflow.
  """

  require Ash.Query

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.Called

  @typedoc "A step that leads back; `straight?` when it runs the workflow itself."
  @type found :: %{id: String.t() | nil, straight?: boolean()}

  @doc "The steps of `draft` that lead back to the workflow `workflow_id` of `site_id`, in their order."
  @spec steps(map() | nil, String.t(), String.t() | nil) :: [found()]
  def steps(%{"steps" => steps}, site_id, "" <> _ = workflow_id) when is_list(steps) do
    calls = for step <- steps, id = Called.of_step(step), do: {step["id"], id}
    others = for {_step, id} <- calls, id != workflow_id, uniq: true, do: id
    back = back(Map.new(others, &{&1, [&1]}), others, site_id, workflow_id, Origin.limit(site_id))

    for {step, id} <- calls,
        id == workflow_id or id in back,
        do: %{id: step, straight?: id == workflow_id}
  end

  def steps(_draft, _site_id, _workflow_id), do: []

  # `from` holds, for each workflow reached, the called ones it was reached from; `ids` are the ones
  # reached last. The called ones that reach `target` are the answer.
  defp back(from, ids, _site_id, target, hops) when ids == [] or hops <= 0,
    do: Map.get(from, target, [])

  defp back(from, ids, site_id, target, hops) do
    reached =
      for {id, calls} <- calls(ids, site_id), called <- calls, reduce: from do
        reached -> Map.update(reached, called, from[id], &Enum.uniq(&1 ++ from[id]))
      end

    moved = for {id, roots} <- reached, id != target, roots != from[id], do: id
    back(reached, moved, site_id, target, hops - 1)
  end

  defp calls(ids, site_id) do
    Workflow
    |> Ash.Query.filter(id in ^ids and state == :active)
    |> Ash.Query.select([:id])
    |> Ash.Query.load(live_version: [:definition])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(&{&1.id, called(&1.live_version)})
  end

  defp called(%{definition: %{"steps" => steps}}) when is_list(steps),
    do: for(step <- steps, id = Called.of_step(step), uniq: true, do: id)

  defp called(_no_version), do: []
end
