# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.RequestRows do
  @moduledoc """
  The read of the Trust page's Requests (`MishkaAutomation.Wait :request_rows` and its master twin,
  `MishkaAutomation.Resources.Fragments.LevelRequestTable`): keeps one workflow's cards when
  `workflow_id` is given, one move's (`move`), those `find` finds by the workflow's name and one
  group (`status`, see the table's moduledoc), selects only what a row draws, loads each card's workflow (its name,
  level and `evidence`, never its draft; the relationship's own read, which reads it with the
  reader, since `:read_any` given here would read it with no reader and find none) and who asked
  for it as the reader may read them (`asked_by_text`), and, when the query has no sort of its own,
  puts the ready ones first (`ready_rank`), then the oldest.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Trust.Checklist
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.Trust

  @select [:id, :site_id, :workflow_id, :purpose, :state, :decision, :until, :inserted_at]
  @workflow [:id, :site_id, :project_id, :name, :level, :state]

  @impl true
  def prepare(query, _opts, context) do
    query
    |> of_workflow(Ash.Query.get_argument(query, :workflow_id))
    |> of_move(Ash.Query.get_argument(query, :move))
    |> found(Ash.Query.get_argument(query, :find))
    |> of_status(Ash.Query.get_argument(query, :status), context)
    |> Ash.Query.select(@select)
    |> Ash.Query.load([:asked_by_text, workflow: workflow()])
    |> sorted(context.actor)
  end

  defp of_workflow(query, nil), do: query
  defp of_workflow(query, id), do: Ash.Query.filter(query, workflow_id == ^id)

  defp of_move(query, nil), do: query

  defp of_move(query, from),
    do: Ash.Query.filter(query, fragment("(? ->> 'from')::int", decision) == ^from)

  defp found(query, text) when is_binary(text) do
    text
    |> String.split()
    |> Enum.take(8)
    |> Enum.reduce(query, &word/2)
  end

  defp found(query, _text), do: query

  defp word(word, query) do
    like = "%" <> Value.escape_like(word) <> "%"
    Ash.Query.filter(query, ilike(workflow.name, ^like))
  end

  defp of_status(query, nil, _context), do: query

  defp of_status(query, :closing, _context) do
    soon = DateTime.add(DateTime.utc_now(), Checklist.closing_days(), :day)
    Ash.Query.filter(query, not is_nil(until) and until <= ^soon)
  end

  defp of_status(query, group, context) do
    ids = for card <- every(query, context), Checklist.request_group(card) == group, do: card.id
    Ash.Query.filter(query, id in ^ids)
  end

  # The same read with no group and no page: every open request it keeps, with its workflow's
  # evidence, to sort into groups.
  defp every(query, context) do
    arguments = Map.drop(query.arguments, [:status])

    query.resource
    |> Ash.Query.for_read(query.action.name, arguments,
      actor: context.actor,
      tenant: query.tenant,
      authorize?: context.authorize?
    )
    |> Ash.Query.unload([:asked_by_text])
    |> Ash.read!()
  end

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
