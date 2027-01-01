# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.EnqueueAdvance do
  @moduledoc """
  Queues the run's `:advance` job (`AshOban.run_trigger/3`) once the action that made the run
  ready has written it, as the actor who asked. One job per run (`one_job/0`): a job is unique by
  its record alone, not by who queued it, so the trigger's scheduler (no actor) adds nothing while
  the person's start (their actor) is queued or running. Two jobs of one run would both run its
  first step. A held run (`MishkaAutomation.Run`'s "Held runs") is queued only once it is
  released; a `skipped` one (ADR 0020) never.

  With `successor: true` a job that still runs does not count, only one not yet started. A wake
  asks for it: its run waits, so the job that parked it walks no more, but Oban may not have
  written down yet that it is done, and an answer that comes in that moment would queue nothing.

  With `lane: :call` the job goes to the call lane's queue (`MishkaAutomation.Engine.Lane`). The uniqueness
  holds over both queues, so a run never has a job in each.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Engine.Lane

  @impl true
  def change(changeset, opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, run ->
      if run.state not in [:held, :skipped], do: enqueue(run, context.actor, opts)
      {:ok, run}
    end)
  end

  @doc """
  Queues the `:advance` job of `run`. `successor: true` is a job queuing the one that goes on
  after it: its own row is still executing, so uniqueness looks only at jobs not yet started.
  """
  @spec enqueue(MishkaAutomation.Run.t(), term(), keyword()) :: :ok
  def enqueue(run, actor, opts \\ []) do
    AshOban.run_trigger(run, :advance, [actor: actor, tenant: run.site_id] ++ job(opts))
    :ok
  end

  @doc """
  The uniqueness of a run's and a branch's `:advance` jobs: one incomplete job per record, whoever
  queued it (the job's arguments also keep the actor, which AshOban's default compares) and in
  whichever queue (Oban's default compares that too).
  """
  @spec one_job() :: keyword()
  def one_job,
    do: [
      period: :infinity,
      states: :incomplete,
      fields: [:worker, :args],
      keys: [:primary_key]
    ]

  @doc "What `opts` (`:successor`, `:lane`) say of the job, for `AshOban.run_trigger/3`."
  @spec job(keyword()) :: keyword()
  def job(opts) do
    lane = opts |> Keyword.get(:lane, :work) |> Lane.job()

    if Keyword.get(opts, :successor, false),
      do: [unique: Keyword.put(one_job(), :states, [:available, :scheduled, :retryable])] ++ lane,
      else: lane
  end
end
