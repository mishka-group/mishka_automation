# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.DropAfterFailures do
  @moduledoc """
  `MishkaAutomation.Workflow`'s `:drop_after_failures`: a run of the workflow ended
  (`:run_ended`, after commit). When its last runs at this level ended failed in a row as often as
  its site says (`MishkaAutomation.Workflow.Trust.rule/1`, `drop_after`, 3 unless set), it drops one
  level by itself (`:drop_for_failures`), and the ledger keeps the drop as it keeps a person's
  lower, with nobody as its maker and the why "By itself: 3 runs in a row failed."
  (`MishkaAutomation.Resources.Changes.DropLevel`).

  "In a row" counts the runs that finished at this level, newest first by when they ended: a
  succeeded run breaks the row, a failed one counts, and a cancelled one counts for neither side.
  A sandbox run never counts. A workflow at level 1 stays where it is. After a drop the row starts
  again, so the next drop takes as many new failures.

  One read for most ends: the newest finished runs of the workflow. Only when they all failed is
  the workflow locked (`FOR UPDATE`, so two runs ending at once drop it once) and the row read
  again from its last level change, then the drop written.

  ## Telemetry

  `[:mishka_cms, :automation_level, :dropped_by_failures]` (`dropped_event/0`) after a drop, with
  the measurement `:count` (`1`) and the metadata `:site_id`, `:workflow_id`, `:from` (the level
  before) and `:failed` (the runs in a row).
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.{LevelChange, Run, Workflow}
  alias MishkaAutomation.Workflow.Trust

  @dropped [:mishka_cms, :automation_level, :dropped_by_failures]

  @doc "Attach to it to hear a level drop after failed runs (see the moduledoc)."
  @spec dropped_event() :: [atom()]
  def dropped_event, do: @dropped

  @impl Ash.Resource.Actions.Implementation
  def run(%{arguments: %{signal: %{workflow_id: id}}, tenant: site_id}, _opts, _context)
      when is_binary(site_id) do
    rule = Trust.rule(site_id)

    case all_failed?(id, site_id, rule.drop_after, nil) do
      true -> locked(id, site_id, rule.drop_after)
      false -> :ok
    end
  end

  def run(_input, _opts, _context), do: :ok

  defp locked(id, site_id, failed) do
    with {:ok, %{level: level} = workflow} when level > 1 <- workflow(id, site_id),
         true <- all_failed?(id, site_id, failed, since(id, site_id)),
         {:ok, _dropped} <- drop(workflow, failed) do
      :telemetry.execute(@dropped, %{count: 1}, %{
        site_id: site_id,
        workflow_id: id,
        from: level,
        failed: failed
      })

      :ok
    else
      {:error, error} -> {:error, error}
      _stays -> :ok
    end
  end

  defp workflow(id, site_id) do
    Workflow
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false, tenant: site_id)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one(authorize?: false, tenant: site_id)
  end

  # Whether the newest `count` finished runs (succeeded or failed, at this level when `since` is
  # given) are `count` and all failed.
  defp all_failed?(id, site_id, count, since) do
    Run
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false, tenant: site_id)
    |> Ash.Query.filter(
      workflow_id == ^id and sandbox == false and state in [:succeeded, :failed] and
        not is_nil(finished_at)
    )
    |> after_change(since)
    |> Ash.Query.sort(finished_at: :desc)
    |> Ash.Query.limit(count)
    |> Ash.Query.select([:state])
    |> Ash.read!(authorize?: false, tenant: site_id)
    |> then(&(length(&1) == count and Enum.all?(&1, fn run -> run.state == :failed end)))
  end

  defp after_change(query, nil), do: query
  defp after_change(query, since), do: Ash.Query.filter(query, finished_at > ^since)

  # When its level last changed (a refusal changes nothing); nil when it never did.
  defp since(id, site_id) do
    LevelChange
    |> Ash.Query.filter(workflow_id == ^id and kind != :refused)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:inserted_at])
    |> Ash.read_one!(authorize?: false, tenant: site_id)
    |> case do
      %{inserted_at: at} -> at
      nil -> nil
    end
  end

  defp drop(workflow, failed) do
    workflow
    |> Ash.Changeset.for_update(:drop_for_failures, %{failed: failed},
      authorize?: false,
      tenant: workflow.site_id
    )
    |> Ash.update()
  end
end
