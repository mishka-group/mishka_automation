# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Needs.Wake do
  @moduledoc """
  Lets go what waited for something that is back, on every site: the work of
  `MishkaAutomation.Wait :release_needing` (`MishkaAutomation.Engine.Needs`, #348).

  It reads the workflows and the open waits that wait for something, and ends there when there are
  none: two reads. For each site with some it asks the reasons once for all of them
  (`MishkaAutomation.Engine.Needs.missing/2`, after `refresh/1`, since another node may have made the
  change), and then:

    * a workflow's starts with nothing missing wait as any other start, under the site's start lock
      (`MishkaAutomation.Run :needs_met`), and its `:start_waiting` job lets them begin at once, in
      order, within its starts a minute (`MishkaAutomation.Triggers.Waiting`);
    * a step with nothing missing begins (`MishkaAutomation.Wait :needs_met`). A run whose job has not
      written yet that it waits is looked at again in a few seconds.

  A workflow whose needs are all still missing is not written.
  """

  require Ash.Query

  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.{Run, Wait, Workflow}
  alias MishkaAutomation.Triggers.Waiting

  @doc "One pass, see the moduledoc; answers how many workflows and steps go on."
  @spec run() :: non_neg_integer()
  def run do
    workflows = Enum.group_by(workflows(), & &1.site_id)
    steps = Enum.group_by(steps(), & &1.site_id)

    [workflows, steps]
    |> Enum.flat_map(&Map.keys/1)
    |> Enum.uniq()
    |> Enum.sum_by(&of_site(&1, workflows[&1] || [], steps[&1] || []))
  end

  defp workflows do
    Workflow
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(fragment("? <> '{}'", waits_for))
    |> Ash.Query.select([:id, :site_id, :waits_for])
    |> Ash.read!(authorize?: false, page: false)
  end

  defp steps do
    Wait
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(state == :open and purpose == :needs)
    |> Ash.Query.sort(run_id: :asc, id: :asc)
    |> Ash.read!(authorize?: false, page: false)
  end

  defp of_site(site_id, workflows, steps) do
    :ok = Needs.refresh(site_id)

    asked =
      Enum.uniq(Enum.flat_map(workflows, & &1.waits_for) ++ Enum.flat_map(steps, & &1.needs))

    missing = asked |> Needs.missing(site_id) |> Map.keys()
    back = asked -- missing

    workflows = Enum.filter(workflows, &any?(&1.waits_for, back))
    steps = Enum.reject(steps, &any?(&1.needs, missing))
    {parked, busy} = steps |> with_states(site_id) |> Enum.split_with(&parked?/1)

    if workflows != [], do: go_on(site_id, workflows, back, missing)
    released = Enum.sum_by(parked, &release/1)
    if busy != [], do: Needs.look_again()

    told(site_id, length(workflows), released, back)
  end

  defp with_states([], _site_id), do: []

  defp with_states(steps, site_id),
    do: Ash.load!(steps, [run: [:state], branch: [:state]], tenant: site_id, authorize?: false)

  defp any?(needs, among), do: Enum.any?(needs, &(&1 in among))

  defp parked?(%{branch: %{state: state}}), do: state == :waiting
  defp parked?(%{run: %{state: state}}), do: state == :waiting

  # Under the start lock, so a start that is being written now is either among them or finds the
  # workflow no longer waiting, and says again that it does.
  defp go_on(site_id, workflows, back, missing) do
    ids = Enum.map(workflows, & &1.id)

    :ok =
      Fire.locked(%{site_id: site_id}, fn ->
        Workflow
        |> Ash.Query.filter(id in ^ids)
        |> update(:needs_back, %{needs: back}, site_id)

        Run
        |> Ash.Query.filter(
          workflow_id in ^ids and state == :held and held_for == :needs and
            not fragment("? && ?::text[]", needs, ^missing)
        )
        |> update(:needs_met, %{}, site_id)

        now = DateTime.utc_now()
        Enum.each(workflows, &Waiting.queue(&1, now))
      end)
  end

  defp update(query, action, input, site_id) do
    %Ash.BulkResult{status: :success} =
      Ash.bulk_update(query, action, input,
        tenant: site_id,
        authorize?: false,
        strategy: [:atomic, :atomic_batches, :stream],
        return_errors?: true,
        notify?: true
      )
  end

  # Another server's pass let it go first, its time came or its run was stopped: nothing is left.
  defp release(wait) do
    wait
    |> Ash.Changeset.for_update(:needs_met, %{}, tenant: wait.site_id, authorize?: false)
    |> Ash.update()
    |> case do
      {:ok, _released} -> 1
      {:error, %Ash.Error.Invalid{}} -> 0
      {:error, error} -> raise error
    end
  end

  defp told(_site_id, 0, 0, _back), do: 0

  defp told(site_id, workflows, steps, back) do
    :telemetry.execute(Needs.back_event(), %{workflows: workflows, steps: steps}, %{
      site_id: site_id,
      needs: back
    })

    workflows + steps
  end
end
