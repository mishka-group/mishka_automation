# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.TurnedDown do
  @moduledoc """
  The records a person said no to, for a read that names the later step of its workflow that asks
  (`leave_refused` of `MishkaAutomation.StepType.ToolCall`): "Refresh an old post" does not offer a
  post again after a no.

  It is read from the workflow's own runs, so nothing more is kept: the newest 100 cards of that
  step in real runs that a person answered with a no name the runs, and each record the read handed on
  there is left out, with the moment it was read, the newest 200 of them: each is a condition of the
  read's query. A record changed since then is offered again
  (`MishkaAutomation.Tools.Run`), and so is one whose run the workflow does not keep any more ("Keep
  run records for"). A card that ran out with no answer refuses nothing.
  """

  require Ash.Query

  alias MishkaAutomation.{Run, StepRun, Wait}

  @most 100
  @most_records 200

  @type refused :: %{id: String.t(), at: DateTime.t()}

  @doc """
  The records step `reader` handed on in the runs of the workflow of run `run_id` in which step
  `asks` was turned down (three reads, two with none).
  """
  @spec of(String.t(), String.t(), String.t(), String.t()) :: [refused()]
  def of(run_id, reader, asks, site_id) do
    opts = [tenant: site_id, authorize?: false]

    with %{workflow_id: workflow_id} <-
           Run
           |> Ash.Query.filter(id == ^run_id)
           |> Ash.Query.select([:workflow_id])
           |> Ash.read_one!(opts),
         [_one | _more] = run_ids <- refused_in(workflow_id, asks, opts) do
      run_ids |> read_in(reader, opts) |> Enum.flat_map(&records/1) |> newest()
    else
      _none -> []
    end
  end

  defp refused_in(workflow_id, asks, opts) do
    Wait
    |> Ash.Query.filter(
      step_id == ^asks and answer["answer"] == "rejected" and run.workflow_id == ^workflow_id and
        run.sandbox == false
    )
    |> Ash.Query.sort(answered_at: :desc)
    |> Ash.Query.select([:run_id])
    |> Ash.Query.limit(@most)
    |> Ash.read!(opts)
    |> Enum.map(& &1.run_id)
  end

  defp read_in(run_ids, reader, opts) do
    StepRun
    |> Ash.Query.filter(run_id in ^run_ids and step_id == ^reader and state == :succeeded)
    |> Ash.Query.select([:output, :finished_at])
    |> Ash.read!(opts)
  end

  defp records(%{output: %{"records" => records}, finished_at: %DateTime{} = at})
       when is_list(records),
       do: for(%{"id" => id} when is_binary(id) <- records, do: %{id: id, at: at})

  defp records(_no_records), do: []

  # One no a record, the newest.
  defp newest(refused),
    do:
      refused
      |> Enum.sort_by(& &1.at, {:desc, DateTime})
      |> Enum.uniq_by(& &1.id)
      |> Enum.take(@most_records)
end
