# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Since do
  @moduledoc """
  The time a read goes on from when it names a later step of its workflow that must have done its work
  (`since_done` of `MishkaAutomation.StepType.ToolCall`): a newsletter reads the posts since the last
  issue that was sent, however the run began.

  It is read from the workflow's own runs, so nothing more is kept:

    * the last real run in which that step succeeded and everything it sends was delivered
      (`MishkaAutomation.Effect`): the moment this step read in that run. A run a person turned down,
      one that failed and a sandbox run move nothing, so what they read is read again;
    * none yet: the time the first real run was given, so what an unsent first issue told stays new.

  Runs older than the workflow keeps ("Keep run records for") are gone, with their moment.
  """

  require Ash.Query

  alias MishkaAutomation.{Effect, Run, StepRun}

  @doc """
  `{:done, time}`, the moment step `reader` read in the last real run of the workflow of run `run_id`
  in which step `done` did its work (at most three reads); `{:first, data}` with what the workflow's
  first real run was given when there is none; nil for a run that is not kept.
  """
  @spec last(String.t(), String.t(), String.t(), String.t()) ::
          {:done, DateTime.t()} | {:first, map()} | nil
  def last(run_id, reader, done, site_id) do
    opts = [tenant: site_id, authorize?: false]

    with %{workflow_id: id} <- Run |> Ash.Query.filter(id == ^run_id) |> one([:workflow_id], opts) do
      case sent(id, done, opts) do
        nil -> first(id, opts)
        %{run_id: sent_in} -> read_at(sent_in, reader, opts)
      end
    end
  end

  defp sent(workflow_id, done, opts) do
    StepRun
    |> Ash.Query.filter(
      step_id == ^done and state == :succeeded and recorded == false and
        run.workflow_id == ^workflow_id and run.sandbox == false and
        not exists(Effect, step_run_id == parent(id) and state != :delivered)
    )
    |> Ash.Query.sort(inserted_at: :desc)
    |> one([:run_id], opts)
  end

  defp read_at(run_id, reader, opts) do
    StepRun
    |> Ash.Query.filter(run_id == ^run_id and step_id == ^reader and state == :succeeded)
    |> Ash.Query.sort(inserted_at: :desc)
    |> one([:finished_at, :run_ms], opts)
    |> case do
      %{finished_at: %DateTime{} = at, run_ms: ms} ->
        {:done, DateTime.add(at, -(ms || 0), :millisecond)}

      _not_read ->
        nil
    end
  end

  defp first(workflow_id, opts) do
    Run
    |> Ash.Query.filter(workflow_id == ^workflow_id and sandbox == false)
    |> Ash.Query.sort(inserted_at: :asc)
    |> one([:input], opts)
    |> then(&{:first, %{"input" => (&1 && &1.input) || %{}}})
  end

  defp one(query, fields, opts),
    do: query |> Ash.Query.select(fields) |> Ash.Query.limit(1) |> Ash.read_one!(opts)
end
