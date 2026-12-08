# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.ReleaseHeld do
  @moduledoc """
  `MishkaAutomation.Run`'s `:release_held` (a run ended, `:run_ended`) and `:release_all_held`
  (every five minutes, for each site): the oldest held runs of the site start, one after the
  other, while their workflow has a free slot (`max_parallel_runs`) and the site has one ("Runs
  at once on this site", `MishkaAutomation.Resources.Actions.Fire.site_free_slots/1`), under the
  start lock every fire takes (`Fire.locked/2`). Each starts with `:release`: queued, its time
  limit counted from now, its job run as the person who started it. Held runs of a workflow that
  is no longer live are cancelled with a sentence.

  One release reads the site's free slots (one count), its held runs, oldest first, with their
  workflows (two reads), and the runs going of those workflows (one read), then writes each run it
  starts or cancels. It looks at no more held runs than the site has free slots, and at most 500.

  ## Telemetry

  `[:mishka_cms, :automation_run, :released]` (`released_event/0`) for each held run that starts,
  with the measurement `:waited_ms` and the metadata `:site_id`, `:workflow_id`, `:run_id` and
  `:held_for` (the limit that held it).
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.Run
  alias MishkaAutomation.Settings.Defaults

  @released [:mishka_cms, :automation_run, :released]
  @going [:queued, :running, :waiting]
  @most 500

  @doc "Attach to it to hear a held run start (see the moduledoc)."
  @spec released_event() :: [atom()]
  def released_event, do: @released

  @impl Ash.Resource.Actions.Implementation
  def run(%{action: %{name: name}, tenant: site_id}, _opts, _context)
      when name in [:release_held, :release_all_held] and is_binary(site_id),
      do: release(site_id)

  def run(_input, _opts, _context), do: :ok

  @doc "Starts the oldest held runs of `site_id` while they have free slots (see the moduledoc)."
  @spec release(String.t()) :: :ok | {:error, term()}
  def release(site_id) do
    case Fire.locked(%{site_id: site_id}, fn -> held(site_id) end) do
      {:error, _error} = error -> error
      _done -> :ok
    end
  end

  defp held(site_id) do
    free = Fire.site_free_slots(site_id)
    runs = oldest(site_id, free)
    going = going(site_id, runs)

    Enum.reduce(runs, {free, going}, fn run, {free, going} ->
      next(run, run.workflow, free, going)
    end)
  end

  # A held run of a workflow that is no longer live is cancelled, whatever the slots.
  defp next(run, %{state: state}, free, going) when state != :active do
    reason = gettext("The workflow stopped being live before this run's turn came.")

    run
    |> Ash.Changeset.for_update(:cancel, %{reason: reason}, engine(run, nil))
    |> Ash.update!()

    {free, going}
  end

  defp next(run, workflow, free, going) do
    taken = Map.get(going, workflow.id, 0)

    case free > 0 and taken < workflow.max_parallel_runs do
      true ->
        start(run, workflow)
        {free - 1, Map.put(going, workflow.id, taken + 1)}

      false ->
        {free, going}
    end
  end

  # Every held run of a workflow that is no longer live, and the oldest others up to the site's
  # free slots (a run whose workflow is full is passed over, so a few more are read).
  defp oldest(site_id, free) do
    Run
    |> Ash.Query.filter(state == :held)
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.limit(min(max(free * 4, 20), @most))
    |> Ash.Query.load(:workflow)
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp going(_site_id, []), do: %{}

  defp going(site_id, runs) do
    ids = runs |> Enum.map(& &1.workflow_id) |> Enum.uniq()

    Run
    |> Ash.Query.filter(workflow_id in ^ids and sandbox == false and state in ^@going)
    |> Ash.Query.select([:workflow_id])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.frequencies_by(& &1.workflow_id)
  end

  defp start(run, workflow) do
    released =
      run
      |> Ash.Changeset.for_update(
        :release,
        %{deadline_at: deadline(workflow)},
        engine(run, actor(run))
      )
      |> Ash.update!()

    :telemetry.execute(
      @released,
      %{waited_ms: DateTime.diff(released.updated_at, run.inserted_at, :millisecond)},
      %{
        site_id: run.site_id,
        workflow_id: run.workflow_id,
        run_id: run.id,
        held_for: run.held_for
      }
    )
  end

  defp actor(%{started_by_id: nil}), do: nil

  defp actor(%{started_by_id: id}) do
    case MishkaAutomation.Engine.Actor.lookup(%{"id" => id}) do
      {:ok, actor} -> actor
      {:error, _gone} -> nil
    end
  end

  defp engine(run, actor), do: [tenant: run.site_id, actor: actor, authorize?: false]

  defp deadline(workflow) do
    case Defaults.run_limit(workflow.max_run_seconds, Defaults.get(workflow.site_id)) do
      nil -> nil
      seconds -> DateTime.add(DateTime.utc_now(), seconds, :second)
    end
  end
end
