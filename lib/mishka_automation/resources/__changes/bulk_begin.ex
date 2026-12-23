# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BulkBegin do
  @moduledoc """
  Keeps the rows of a new bulk work (`MishkaAutomation.BulkWork`) and queues its job, in the work's
  own transaction, so a work never has half its rows.

  `:begin` takes the workflows named that the person reads, in the order they were named.
  `:undo` takes the workflows the work named changed (its `done` rows), for the kind that takes it
  back (`MishkaAutomation.Bulk.undo_kind/1`); the work it takes back is closed. It is refused for a
  work that is not the person's, that still works, or that changed nothing.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{Bulk, BulkRow, BulkWork, Workflow}

  @engine %{private: %{ash_oban?: true}}

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Changeset.before_action(&taken(&1, context.actor))
    |> Changeset.after_action(fn changeset, work ->
      keep(work, changeset.context.bulk_rows)
      AshOban.run_trigger(work, :go, tenant: work.site_id)
      {:ok, work}
    end)
    |> Changeset.after_transaction(fn
      _changeset, {:ok, work} ->
        Bulk.moved(work)
        {:ok, work}

      _changeset, refused ->
        refused
    end)
  end

  defp taken(%{action: %{name: :begin}} = changeset, actor) do
    changeset
    |> Changeset.get_argument(:workflow_ids)
    |> Enum.uniq()
    |> read(actor)
    |> put(changeset)
  end

  defp taken(changeset, actor) do
    id = Changeset.get_attribute(changeset, :undo_of_id)

    with {:ok, %{} = work} <- Ash.get(BulkWork, id, actor: actor, tenant: changeset.tenant),
         true <- Bulk.undo?(work),
         {:ok, _closed} <- Bulk.close(work, actor) do
      work
      |> done()
      |> put(Changeset.force_change_attribute(changeset, :kind, Bulk.undo_kind(work.kind)))
    else
      _refused ->
        Changeset.add_error(changeset,
          field: :undo_of_id,
          message: gettext("This cannot be undone any more.")
        )
    end
  end

  defp put([], changeset),
    do:
      Changeset.add_error(changeset,
        field: :workflow_ids,
        message:
          gettext("None of the workflows you picked is in this list any more. Nothing was done.")
      )

  defp put(rows, changeset) do
    changeset
    |> Changeset.set_context(%{bulk_rows: rows})
    |> Changeset.force_change_attribute(:total, length(rows))
  end

  defp read(ids, actor) do
    found =
      Workflow
      |> Ash.Query.for_read(:read_any, %{}, actor: actor)
      |> Ash.Query.filter(id in ^ids)
      |> Ash.Query.select([:id, :site_id, :name])
      |> Ash.read!()
      |> Map.new(&{&1.id, &1})

    for id <- ids, workflow = found[id] do
      %{workflow_id: id, site_id: workflow.site_id, name: workflow.name}
    end
  end

  defp done(work) do
    BulkRow
    |> Ash.Query.filter(work_id == ^work.id and state == :done)
    |> Ash.Query.sort(position: :asc)
    |> Ash.read!(context: @engine)
    |> Enum.map(&%{workflow_id: &1.workflow_id, site_id: &1.site_id, name: to_string(&1.name)})
  end

  defp keep(work, rows) do
    %Ash.BulkResult{status: :success} =
      rows
      |> Enum.with_index(fn row, at -> Map.merge(row, %{work_id: work.id, position: at}) end)
      |> Ash.bulk_create(BulkRow, :add,
        context: @engine,
        batch_size: 500,
        return_records?: false,
        return_errors?: true,
        stop_on_error?: true
      )
  end
end
