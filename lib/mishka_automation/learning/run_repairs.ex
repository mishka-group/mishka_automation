# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.RunRepairs do
  @moduledoc """
  The repaired checks of a run (#423): what `MishkaAutomation.Evals.Repairs` calls repaired, each as a
  `MishkaAutomation.Learning.Repair` for the lesson writer.

  `MishkaAutomation.Run :teach` looks at a live run once, in a job of its own after the run is over, so nothing of the
  run waits for it. The job is queued with the run's end, and only for a run with a step that has a check: a run that
  waits, a sandbox try, a try of an example and a memory run queue none.

  A run teaches nothing when it is a held-back example or starts as one does
  (`MishkaAutomation.Evals.Sealed.of_runs/2`), or when its workflow is a bot's own or a try of a template.

  At most five checks of a run are read: those that hold the step before those that only warn, and of one check of one
  step the first repair. The plugins of `"automation:lessons:evidence"` may drop one or add their own.

  The writer is sent the step's name and note, the check's name, what it found with at most ten places, the answer
  before and after, and what a person said with "Try again", each cut at 4,000 letters. None of it is kept with the lesson.

  A repaired run is offered as an example of its workflow's suite too, when there is one
  (`MishkaAutomation.Evals.Source.Repairs`).

  Queries: one for a run that repaired nothing. Else its workflow and version, the held-back examples, the step runs
  and the answers of its cards, before what the writer and the suite take.
  """

  require Ash.Query

  alias MishkaAutomation.Engine.StepChecks
  alias MishkaAutomation.Evals.{Candidates, OfRun, Repairs, Sealed}
  alias MishkaAutomation.Learning.Repair
  alias MishkaAutomation.Learning.Repairs, as: Read
  alias MishkaAutomation.{Run, StepRun, Wait}

  @most 5
  @letters 4_000
  @learned [:new, :same, :replaces]

  @doc "Has the lesson writer read each repaired check of `run`, and offers the run to its workflow's suite."
  @spec teach(Run.t()) :: :ok
  def teach(%{id: id, site_id: site_id} = run) do
    with [_one | _more] = repaired <- Repairs.of_run(id, tenant: site_id, authorize?: false),
         %{workflow: %{listed: true}} = run <- whole(run),
         true <- MapSet.size(Sealed.of_runs([run], site_id)) == 0 do
      [{first, _round} | _more] = repaired = first_of_each(repaired)
      reviews = repaired |> repairs(run) |> Read.read(site_id)

      Candidates.of_repair(run, %{
        check: StepChecks.named(first),
        lesson: Enum.any?(reviews, &(&1.came in @learned))
      })
    end

    :ok
  end

  defp whole(run),
    do:
      Ash.load!(run, [version: [:definition], workflow: [:id, :project_id, :listed]],
        tenant: run.site_id,
        authorize?: false
      )

  defp first_of_each(repaired) do
    repaired
    |> Enum.uniq_by(fn %{failed: row} -> {row.step_id, row.check, row.name} end)
    |> Enum.sort_by(fn %{failed: row} -> row.when_fails == :note end)
    |> Enum.take(@most)
    |> Enum.map(&{&1.failed, &1.round})
  end

  defp repairs(repaired, run) do
    steps = Map.new(run.version.definition["steps"], &{&1["id"], &1})
    ids = repaired |> Enum.map(fn {row, _round} -> row.step_id end) |> Enum.uniq()
    tries = tries(run, ids)
    said = said(run, ids)

    for {row, round} <- repaired,
        %{} = before <- [Enum.find(tries, &(&1.id == row.step_run_id))],
        %{} = later <- [passed(tries, before, round - row.round)],
        do: repair(row, round, {before, later}, %{run: run, step: steps[row.step_id], said: said})
  end

  # Each round is the visit after the one before it, in the same branch.
  defp passed(tries, before, rounds) do
    Enum.find(
      tries,
      &(&1.step_id == before.step_id and &1.branch_id == before.branch_id and
          &1.visit == before.visit + rounds and &1.state == :succeeded)
    )
  end

  defp tries(run, step_ids) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id and step_id in ^step_ids)
    |> Ash.Query.select([
      :id,
      :step_id,
      :branch_id,
      :visit,
      :state,
      :output,
      :touched,
      :inserted_at
    ])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.read!(tenant: run.site_id, authorize?: false)
  end

  defp said(run, step_ids) do
    Wait
    |> Ash.Query.filter(
      run_id == ^run.id and step_id in ^step_ids and answer_kind == :changes and
        not is_nil(answered_at)
    )
    |> Ash.Query.select([:id, :step_id, :answer, :answered_at])
    |> Ash.Query.sort(answered_at: :asc)
    |> Ash.read!(tenant: run.site_id, authorize?: false)
  end

  defp repair(row, round, {before, later}, %{run: run, step: step, said: said}) do
    %Repair{
      kind: :check,
      site_id: run.site_id,
      project_id: run.workflow.project_id,
      workflow_id: run.workflow_id,
      run_id: run.id,
      step_id: row.step_id,
      check: row.check,
      name: StepChecks.named(row),
      failed_round: row.round,
      passed_round: round,
      about: about(step),
      found: row.reason,
      places: StepChecks.places_of(row.evidence),
      before: wrote(before),
      after: wrote(later),
      asked: asked(said, before, later),
      outside: before.touched != [] or later.touched != []
    }
  end

  defp about(%{"name" => name} = step),
    do: [name, step["note"]] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join("\n") |> cut()

  defp about(_gone), do: ""

  # An answer of one text is that text, any other its fields as they are.
  defp wrote(%{output: %{} = output}) do
    case OfRun.wrote(%{"output" => output}) do
      fields when map_size(fields) == 1 -> fields |> Map.values() |> hd() |> text() |> cut()
      fields -> fields |> text() |> cut()
    end
  end

  defp wrote(_no_output), do: ""

  defp text(text) when is_binary(text), do: text
  defp text(data), do: JSON.encode!(data)

  # What a person said with "Try again" between the two.
  defp asked(said, before, later) do
    said
    |> Enum.filter(
      &(&1.step_id == before.step_id and DateTime.after?(&1.answered_at, before.inserted_at) and
          DateTime.before?(&1.answered_at, later.inserted_at))
    )
    |> Enum.map(&(&1.answer || %{})["note"])
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n")
    |> cut()
  end

  defp cut(text), do: String.slice(text, 0, @letters)
end
