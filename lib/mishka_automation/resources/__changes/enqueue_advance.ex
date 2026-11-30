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

  @doc "Queues the `:advance` job of `run`."
  @spec enqueue(MishkaAutomation.Run.t(), term()) :: :ok
  def enqueue(run, actor) do
    AshOban.run_trigger(run, :advance, actor: actor, tenant: run.site_id)
    :ok
  end
end
