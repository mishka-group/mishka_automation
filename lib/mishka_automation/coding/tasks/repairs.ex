# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Repairs do
  @moduledoc """
  The repaired checks of a coding task (#423): a check that failed in one round of what its agent handed in
  (`MishkaAutomation.CodingSubmit`) and passed in a later one, each as a `MishkaAutomation.Learning.Repair` for the
  lesson writer.

  Once a task on a repository is done, `MishkaAutomation.CodingTask :teach` looks at it, once. A task of a sandbox try
  or of a case on Evals teaches nothing, nor does one without a repository.

  What is no repair:

    * the same commits checked a second time: nothing was mended;
    * a check that had no result, or that was not asked for in the later round;
    * a check that passed beside a line of the change that switches it off, also when that line is known
      (`MishkaAutomation.Coding.Checks.Skips`).

  Of one check the last round that failed and the first that passed after it count. At most five checks of a task are
  read, those that failed first before the others. The plugins of `"automation:lessons:evidence"`
  (`MishkaAutomation.Events.lessons_evidence/0`) may drop one or add their own.

  The writer is sent the title of the task, what the check printed, the places it named, the change of those files and
  what the agent said of it, each cut at 4,000 letters. None of it is kept with the lesson.
  """

  require Ash.Query

  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.Coding.Checks.{Diff, Found, Outcome}
  alias MishkaAutomation.{CodingSubmit, CodingTask}
  alias MishkaAutomation.Learning.{Repair, Repairs}

  @most 5
  @places 10
  @files 3
  @letters 4_000

  @doc "Has the lesson writer read each repaired check of `task`. One read of its rounds, and one of its run and one
  a patch when something was repaired."
  @spec teach(CodingTask.t()) :: :ok
  def teach(task) do
    _reviews = task |> of_task() |> Repairs.read(task.site_id)
    :ok
  end

  @doc "The repaired checks of `task`, see the moduledoc."
  @spec of_task(CodingTask.t()) :: [Repair.t()]
  def of_task(%{repository_key: nil}), do: []

  def of_task(task) do
    rounds = rounds(task)
    repaired = rounds |> pairs() |> Enum.take(@most)

    patches =
      repaired
      |> Enum.map(& &1.passed)
      |> Enum.uniq_by(& &1.id)
      |> Map.new(&{&1.id, Checks.patch(&1, nil)})

    workflow_id = if repaired != [], do: workflow_id(task)

    for pair <- repaired,
        do: %{repair(pair, task, patches[pair.passed.id]) | workflow_id: workflow_id}
  end

  defp workflow_id(%{run_id: nil}), do: nil

  defp workflow_id(task),
    do:
      task
      |> Ash.load!(:workflow_id, tenant: task.site_id, authorize?: false)
      |> Map.fetch!(:workflow_id)

  defp rounds(task) do
    CodingSubmit
    |> Ash.Query.filter(task_id == ^task.id and state in [:passed, :failed])
    |> Ash.Query.select([:id, :site_id, :round, :summary, :results, :source_id])
    |> Ash.Query.sort(round: :asc)
    |> Ash.read!(tenant: task.site_id, authorize?: false)
  end

  defp pairs(rounds) do
    said = for round <- rounds, %{"at" => "head"} = one <- round.results, do: {round, one}

    said
    |> Enum.group_by(fn {_round, one} -> one["key"] end)
    |> Enum.flat_map(fn {key, said} -> key |> pair(said) |> List.wrap() end)
    |> Enum.sort_by(&{&1.failed.round, &1.key})
  end

  defp pair(key, said) do
    with {failed, found} <- last_before_it_passed(said),
         {passed, _clean} <-
           Enum.find(said, fn {round, one} ->
             round.round > failed.round and clean?(one) and commits(round) != commits(failed)
           end) do
      %{key: key, failed: failed, found: found, passed: passed}
    else
      _no_repair -> nil
    end
  end

  # The last red one that a green one follows.
  defp last_before_it_passed(said) do
    greens = for {round, one} <- said, clean?(one), do: round.round

    said
    |> Enum.filter(fn {round, one} ->
      one["state"] == "failed" and Enum.any?(greens, &(&1 > round.round))
    end)
    |> List.last()
  end

  defp clean?(one), do: one["state"] == "passed" and one["skips"] in [nil, []]
  defp commits(round), do: round.source_id || round.id

  defp repair(%{key: key, failed: failed, found: one, passed: passed}, task, patch) do
    found = Found.in_result(one, Checks.folder(task, key))

    %Repair{
      kind: :coding,
      site_id: task.site_id,
      project_id: task.project_id,
      run_id: task.run_id,
      task_id: task.id,
      step_id: task.step_id,
      repository_key: task.repository_key,
      check: key,
      name: Outcome.label(key),
      failed_round: failed.round,
      passed_round: passed.round,
      about: cut(task.title || ""),
      found: sentence(found, one),
      places: found |> Enum.take(@places) |> Enum.map(&"#{Found.place(&1)}: #{Found.said(&1)}"),
      before: printed(one),
      after: mended(passed, found, patch),
      outside: task.outside
    }
  end

  # The first thing it found, in its tool's words.
  defp sentence([first | _more], _one), do: Found.said(first)
  defp sentence([], one), do: one["why"] || one["lines"] |> List.wrap() |> List.last() || ""

  defp printed(one),
    do: one["lines"] |> List.wrap() |> Enum.join("\n") |> String.slice(-@letters..-1//1)

  defp mended(passed, found, patch) do
    files = found |> Enum.map(& &1.file) |> Enum.uniq() |> Enum.take(@files)
    changes = if patch, do: Enum.map(files, &change(&1, patch)), else: []
    [passed.summary || "" | changes] |> Enum.reject(&(&1 == "")) |> Enum.join("\n\n") |> cut()
  end

  defp change(file, patch) do
    case Diff.of(patch, file) do
      %{lines: []} ->
        ""

      %{lines: lines} ->
        Enum.map_join([%{mark: "", text: file} | lines], "\n", &(&1.mark <> &1.text))
    end
  end

  defp cut(text), do: String.slice(text, 0, @letters)
end
