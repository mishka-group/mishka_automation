# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.FarJobs do
  @moduledoc """
  Hears the jobs of receipts another node keeps (#85).

  The core keeps a receipt on the node that ran the operation. When its job runs on another node, the
  core there does not know the receipt, so its "Job done" stage would wait for ever. The job carries
  the receipt's id (`MishkaCmsCore.Agent.Receipts.job_meta/1`), so this handler of Oban's own
  telemetry hands the stage to the writer of the node the job ran on
  (`MishkaAutomation.Receipts.Writer.report/3`), which merges it into the saved receipt.

  A job of a receipt this node keeps is the core's own, and is left to it. An attempt that failed and
  is tried again says nothing: only a job that passed, was discarded or was cancelled has an answer.

  The handler runs in the job's process and only reads a map, a memory table and a mailbox's length.
  A page of another node that saw the change has no such way (`TODO.md`, #350).
  """

  alias MishkaAutomation.Receipts.Writer
  alias MishkaCmsCore.Agent.Receipt.Stage
  alias MishkaCmsCore.Agent.{Receipts, Stages}

  @events [[:oban, :job, :stop], [:oban, :job, :exception]]

  @doc "Starts hearing for the writer `name`; again does nothing more."
  @spec attach(atom()) :: :ok
  def attach(name) do
    detach(name)
    :telemetry.attach_many({__MODULE__, name}, @events, &__MODULE__.heard/4, name)
  end

  @doc "Stops hearing for the writer `name`."
  @spec detach(atom()) :: :ok | {:error, :not_found}
  def detach(name), do: :telemetry.detach({__MODULE__, name})

  @doc false
  def heard(_event, _measurements, %{job: %{meta: %{"receipt_id" => id}} = job} = meta, name)
      when is_binary(id) do
    with answer when not is_nil(answer) <- answer(meta[:state]),
         nil <- Receipts.get_unchecked(id) do
      Writer.report(id, stage(job, answer), name)
    end

    :ok
  end

  def heard(_event, _measurements, _meta, _name), do: :ok

  defp answer(:success), do: {:ok, %{state: :success}}
  defp answer(state) when state in [:discard, :cancelled], do: {:error, state, %{state: state}}
  defp answer(_tried_again), do: nil

  # The stage as the core's own `Stages.JobDone` writes it on the receipt's node.
  defp stage(job, answer) do
    %{
      kind: :job_done,
      name: :job_done,
      layer: :app,
      key: job.worker,
      module: Stages.JobDone
    }
    |> Stage.new(answer)
    |> Stage.to_public()
  end
end
