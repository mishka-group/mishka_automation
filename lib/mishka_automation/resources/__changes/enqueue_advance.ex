# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.EnqueueAdvance do
  @moduledoc """
  Queues the run's `:advance` job (`AshOban.run_trigger/3`) once the action that made the run
  ready has written it, as the actor who asked. AshOban keeps one job per run, so a second request
  while one is queued or running adds nothing.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, run ->
      enqueue(run, context.actor)
      {:ok, run}
    end)
  end

  @doc """
  Queues the `:advance` job of `run`. `successor: true` is a job queuing the one that goes on
  after it: its own row is still executing, so uniqueness looks only at jobs not yet started.
  """
  @spec enqueue(MishkaAutomation.Run.t(), term(), keyword()) :: :ok
  def enqueue(run, actor, opts \\ []) do
    AshOban.run_trigger(run, :advance, [actor: actor, tenant: run.site_id] ++ unique(opts))
    :ok
  end

  @doc false
  @spec unique(keyword()) :: keyword()
  def unique(opts) do
    case Keyword.get(opts, :successor, false) do
      true -> [unique: [period: :infinity, states: [:available, :scheduled, :retryable]]]
      false -> []
    end
  end
end
