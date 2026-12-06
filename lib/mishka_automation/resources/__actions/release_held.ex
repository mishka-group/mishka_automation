# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.ReleaseHeld do
  @moduledoc """
  `MishkaAutomation.Run`'s `:release_held` (a run ended, `:run_ended`) and `:release_all_held`
  (every five minutes, for each workflow of the site with held runs): the oldest held runs of a
  workflow start, as many as it has free slots
  (`MishkaAutomation.Resources.Actions.Fire.free_slots/1`), under the start lock every fire takes
  (`Fire.locked/2`). Each starts with `:release`: queued, its time limit counted from now, its job
  run as the person who started it. Held runs of a workflow that is no longer live are cancelled
  with a sentence.

  ## Telemetry

  `[:mishka_cms, :automation_run, :released]` (`released_event/0`) for each held run that starts,
  with the measurement `:waited_ms` and the metadata `:site_id`, `:workflow_id` and `:run_id`.
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.Run
  alias MishkaAutomation.Settings.Defaults

  @released [:mishka_cms, :automation_run, :released]

  @doc "Attach to it to hear a held run start (see the moduledoc)."
  @spec released_event() :: [atom()]
  def released_event, do: @released

  @impl Ash.Resource.Actions.Implementation
  def run(%{action: %{name: :release_held}, arguments: %{signal: signal}} = input, _opts, _ctx),
    do: release(signal.workflow_id, input.tenant)

  def run(%{action: %{name: :release_all_held}} = input, _opts, _context) do
    Run
    |> Ash.Query.filter(state == :held)
    |> Ash.Query.distinct(:workflow_id)
    |> Ash.Query.select([:workflow_id])
    |> Ash.read!(tenant: input.tenant, authorize?: false)
    |> Enum.reduce_while(:ok, fn run, :ok ->
      case release(run.workflow_id, input.tenant) do
        :ok -> {:cont, :ok}
        {:error, _error} = error -> {:halt, error}
      end
    end)
  end

  defp release(workflow_id, tenant) do
    case Ash.get(MishkaAutomation.Workflow, workflow_id, tenant: tenant, authorize?: false) do
      {:ok, workflow} -> Fire.locked(workflow, fn -> held(workflow) end)
      {:error, _gone} -> :ok
    end
  end

  defp held(%{state: :active} = workflow) do
    workflow
    |> oldest(Fire.free_slots(workflow))
    |> Enum.each(&start(&1, workflow))
  end

  defp held(workflow) do
    reason = gettext("The workflow stopped being live before this run's turn came.")

    workflow
    |> oldest(nil)
    |> Enum.each(fn run ->
      run
      |> Ash.Changeset.for_update(:cancel, %{reason: reason}, engine(run, nil))
      |> Ash.update!()
    end)
  end

  defp oldest(_workflow, 0), do: []

  defp oldest(workflow, limit) do
    Run
    |> Ash.Query.filter(workflow_id == ^workflow.id and state == :held)
    |> Ash.Query.sort(id: :asc)
    |> then(&if(limit, do: Ash.Query.limit(&1, limit), else: &1))
    |> Ash.read!(tenant: workflow.site_id, authorize?: false)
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
      %{site_id: run.site_id, workflow_id: run.workflow_id, run_id: run.id}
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
