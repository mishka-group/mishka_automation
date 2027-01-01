# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.DropAfterFailures do
  @moduledoc """
  `MishkaAutomation.Workflow`'s `:drop_after_failures`: a run of the workflow ended
  (`:run_ended`, after commit). When its last runs at this level ended failed in a row as often as
  its rule says (`MishkaAutomation.Workflow.Trust.rule_of/1`, `drop_after`, 3 unless set), it drops one
  level by itself (`:drop_for_failures`), and the ledger keeps the drop as it keeps a person's
  lower, with nobody as its maker and the why "By itself: 3 runs in a row failed."
  (`MishkaAutomation.Resources.Changes.DropLevel`).

  "In a row" counts the runs that finished at this level, newest first by when they started, as
  the evidence reads them (`MishkaAutomation.Workflow`'s `evidence`): a succeeded run breaks the
  row, a failed one counts, and a cancelled one counts for neither side. A sandbox run never
  counts. "At this level" is since the workflow's `level_since`, the same moment the evidence
  counts from. A workflow at level 1 stays where it is. After a drop the row starts again, so the
  next drop takes as many new failures.

  One read for a run that ended well: the newest finished runs of the workflow, as many as a rule may ask
  for. When the newest failed, one more by its id for its level and its rule, and only when enough did is
  the workflow locked (`FOR UPDATE`, so two runs ending at once drop it once) with its
  `level_since`, and the row read again from then, then the drop written.

  ## Telemetry

  `[:mishka_cms, :automation_level, :dropped_by_failures]` (`dropped_event/0`) after a drop, with
  the measurement `:count` (`1`) and the metadata `:site_id`, `:workflow_id`, `:from` (the level
  before) and `:failed` (the runs in a row).
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.{Run, Workflow}
  alias MishkaAutomation.Workflow.{Trust, TrustRule}

  @dropped [:mishka_cms, :automation_level, :dropped_by_failures]

  @doc "Attach to it to hear a level drop after failed runs (see the moduledoc)."
  @spec dropped_event() :: [atom()]
  def dropped_event, do: @dropped

  @impl Ash.Resource.Actions.Implementation
  def run(%{arguments: %{signal: %{workflow_id: id}}, tenant: site_id}, _opts, _context)
      when is_binary(site_id) do
    with failed when failed > 0 <- failed_in_a_row(id, site_id, nil),
         %{level: level} = workflow when level > 1 <- ruled(id, site_id),
         true <- failed >= Trust.rule_of(workflow).drop_after do
      locked(id, site_id)
    else
      _stays -> :ok
    end
  end

  def run(_input, _opts, _context), do: :ok

  defp ruled(id, site_id) do
    Workflow
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false, tenant: site_id)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :site_id, :level, :trust_rule])
    |> Ash.read_one!(authorize?: false, tenant: site_id)
  end

  defp locked(id, site_id) do
    with {:ok, %{level: level} = workflow} when level > 1 <- to_drop(id, site_id),
         failed = failed_in_a_row(id, site_id, workflow.level_since),
         true <- failed >= Trust.rule_of(workflow).drop_after,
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

  @doc "The workflow `id` of `site_id`, locked, with when its level last changed: what a drop reads first."
  @spec to_drop(String.t(), String.t()) :: {:ok, Workflow.t() | nil} | {:error, term()}
  def to_drop(id, site_id) do
    Workflow
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false, tenant: site_id)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.lock(:for_update)
    |> Ash.Query.load(:level_since)
    |> Ash.read_one(authorize?: false, tenant: site_id)
  end

  # How many of the newest finished runs (succeeded or failed, at this level when `since` is given)
  # failed in a row, the newest first by when they started: as many as a rule may ask for at most.
  defp failed_in_a_row(id, site_id, since) do
    _least..most//_step = TrustRule.range(:drop_after)

    Run
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false, tenant: site_id)
    |> Ash.Query.filter(
      workflow_id == ^id and sandbox == false and state in [:succeeded, :failed]
    )
    |> after_change(since)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(most)
    |> Ash.Query.select([:state])
    |> Ash.read!(authorize?: false, tenant: site_id)
    |> Enum.reduce_while(0, fn
      %{state: :failed}, count -> {:cont, count + 1}
      _ended_well, count -> {:halt, count}
    end)
  end

  defp after_change(query, nil), do: query
  defp after_change(query, since), do: Ash.Query.filter(query, inserted_at >= ^since)

  defp drop(workflow, failed) do
    workflow
    |> Ash.Changeset.for_update(:drop_for_failures, %{failed: failed},
      authorize?: false,
      tenant: workflow.site_id
    )
    |> Ash.update()
  end
end
