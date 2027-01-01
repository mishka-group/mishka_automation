# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.DropAfterChecks do
  @moduledoc """
  `MishkaAutomation.Workflow`'s `:drop_after_checks`: a check held a live step and a person is asked
  (`:check_held`, after commit). When the checks held the workflow's last runs at this level in a row as often
  as its rule says (`MishkaAutomation.Workflow.Trust.rule_of/1`, `drop_checks`, 3 unless set), it drops one level by
  itself (`:drop_for_checks`). Its ledger keeps the drop with nobody as its maker, the checks in its why and
  the runs in its evidence (`held_runs`), and who raised it last is told (`MishkaAutomation.Trust.DropNotice`).

  "In a row" counts the runs that began at this level, newest first: one a check held counts, whatever the
  person answered; one that succeeded with no hold breaks the row; any other counts for neither side. A check
  that had no answer holds a step as a failed one does, so it counts too. A finding marked as known holds
  nothing, so its later runs don't count, and neither does a sandbox run. After a drop the row starts again.
  Level 1 stays.

  The workflow is locked first, so two holds at once drop it once: two reads for a hold, one more for a drop.

  ## Telemetry

  `[:mishka_cms, :automation_level, :dropped_by_checks]` (`dropped_event/0`) after a drop, with the
  measurement `:count` (`1`) and the metadata `:site_id`, `:workflow_id`, `:from` (the level before) and
  `:held` (the runs in a row).
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias MishkaAutomation.Resources.Actions.DropAfterFailures
  alias MishkaAutomation.{Run, StepCheck}
  alias MishkaAutomation.Trust.DropNotice
  alias MishkaAutomation.Workflow.Trust

  @dropped [:mishka_cms, :automation_level, :dropped_by_checks]
  @named 3

  @doc "Attach to it to hear a level drop after held runs (see the moduledoc)."
  @spec dropped_event() :: [atom()]
  def dropped_event, do: @dropped

  @impl Ash.Resource.Actions.Implementation
  def run(%{arguments: %{signal: %{workflow_id: id}}, tenant: site_id}, _opts, _context)
      when is_binary(site_id) do
    with {:ok, %{level: level} = workflow} when level > 1 <-
           DropAfterFailures.to_drop(id, site_id),
         count = Trust.rule_of(workflow).drop_checks,
         [_one | _more] = runs <- held_in_a_row(workflow, count),
         {:ok, dropped} <- drop(workflow, runs) do
      DropNotice.tell(dropped, level)

      :telemetry.execute(@dropped, %{count: 1}, %{
        site_id: site_id,
        workflow_id: id,
        from: level,
        held: count
      })

      :ok
    else
      {:error, error} -> {:error, error}
      _stays -> :ok
    end
  end

  def run(_input, _opts, _context), do: :ok

  # The newest `count` runs at this level, oldest first, when a check held each of them, else none.
  defp held_in_a_row(%{site_id: site_id} = workflow, count) do
    runs =
      Run
      |> Ash.Query.for_read(:read_any, %{}, authorize?: false, tenant: site_id)
      |> Ash.Query.filter(workflow_id == ^workflow.id and sandbox == false)
      |> Ash.Query.filter(state == :succeeded or held_by_check?)
      |> since(workflow.level_since)
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.Query.limit(count)
      |> Ash.Query.select([:id, :number])
      |> Ash.Query.load(:held_by_check?)
      |> Ash.read!(authorize?: false, tenant: site_id)

    if length(runs) == count and Enum.all?(runs, & &1.held_by_check?),
      do: Enum.reverse(runs),
      else: []
  end

  defp since(query, nil), do: query
  defp since(query, since), do: Ash.Query.filter(query, inserted_at >= ^since)

  defp drop(workflow, runs) do
    held = for run <- runs, do: %{"id" => run.id, "number" => run.number}

    workflow
    |> Ash.Changeset.for_update(
      :drop_for_checks,
      %{checks: names(runs, workflow.site_id), evidence: %{"held_runs" => held}},
      authorize?: false,
      tenant: workflow.site_id
    )
    |> Ash.update()
  end

  # What held them, the check that held most of them first: of each step only its last round counts.
  defp names(runs, site_id) do
    StepCheck
    |> Ash.Query.filter(run_id in ^Enum.map(runs, & &1.id) and when_fails != :note)
    |> Ash.Query.select([:run_id, :step_id, :round, :status, :name, :check])
    |> Ash.read!(authorize?: false, tenant: site_id)
    |> Enum.group_by(&{&1.run_id, &1.step_id})
    |> Enum.flat_map(fn {_step, rows} ->
      rows |> last_round() |> Enum.map(&(&1.name || &1.check))
    end)
    |> Enum.frequencies()
    |> Enum.sort_by(fn {name, times} -> {-times, name} end)
    |> Enum.take(@named)
    |> Enum.map(&elem(&1, 0))
  end

  defp last_round(rows) do
    last = rows |> Enum.map(& &1.round) |> Enum.max()
    Enum.filter(rows, &(&1.round == last and &1.status in [:fail, :no_result]))
  end
end
