# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.RequestRows do
  @moduledoc """
  The read of the Trust page's Requests (`MishkaAutomation.Wait :request_rows` and its master twin,
  `MishkaAutomation.Resources.Fragments.LevelRequestTable`): keeps one workflow's cards when
  `workflow_id` is given, selects only what a row draws, loads each card's workflow (its name,
  level and `evidence`, never its draft; the relationship's own read, which reads it with the
  reader, since `:read_any` given here would read it with no reader and find none), and, when the
  query has no sort of its own,
  puts the ready ones first (`ready_rank`), then the oldest.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.Trust.Checklist
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.Trust

  @select [:id, :site_id, :workflow_id, :purpose, :state, :decision, :until, :inserted_at]
  @workflow [:id, :site_id, :project_id, :name, :level, :state]

  @impl true
  def prepare(query, _opts, context) do
    query
    |> of_workflow(Ash.Query.get_argument(query, :workflow_id))
    |> Ash.Query.select(@select)
    |> Ash.Query.load(workflow: workflow())
    |> sorted(context.actor)
  end

  defp of_workflow(query, nil), do: query
  defp of_workflow(query, id), do: Ash.Query.filter(query, workflow_id == ^id)

  defp workflow do
    Workflow
    |> Ash.Query.select(@workflow)
    |> Ash.Query.load(:evidence)
  end

  defp sorted(%Ash.Query{sort: []} = query, actor) do
    lines = actor |> site_id() |> Trust.rule() |> Checklist.by_level()
    Ash.Query.sort(query, ready_rank: {lines, :asc}, inserted_at: :asc, id: :asc)
  end

  defp sorted(query, _actor), do: query

  defp site_id(%{site_id: site_id}), do: site_id
  defp site_id(_nobody), do: nil
end
