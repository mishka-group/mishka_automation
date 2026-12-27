# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Outcome do
  @moduledoc """
  How a round of checks ends (#24, #70). The server runner says what each check answered
  (`MishkaAutomation.Coding.Checks.Told`); whether the work passed is decided here.

    * **passed**: every wanted check passed on the last commit, all the commits that were handed in
      were checked, and the hash of their tree is known. Only a commit with that tree may be opened
      as a pull request;
    * **failed**: a check failed, or what was handed in does not fit the commit it starts from. The
      agent gets the last lines and one more fix round, or a person takes over after the last one;
      A linter whose every finding is marked as known (`MishkaAutomation.Evals.Findings`) fails
      nothing, as long as all it printed was kept: what was cut off could be new. A check that
      passes fails after all when the change adds a line that switches it off
      (`MishkaAutomation.Coding.Checks.Skips`);
    * **no result**: something could not be said (a missing tool, a time that was up, a runner that
      went away). It is nobody's proof, and no fix round is spent on it: a person looks, and may run
      the checks again.

  The evidence comes from the same round: the tests on the first commit alone must fail and on the
  last one pass, or no failing test came first.

  A task is over once its checks passed. What comes after is said by the steps that follow it in its
  workflow; after a task of its own nothing does, and a person takes the branch. When the checks of a step's
  task did not pass, the step takes its path "failed" and no person has to.

  A result changes the task only while the task waits for it. What the checks printed is text of a
  stranger's program: it is kept without the keys and passwords it holds.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.{Checks, Clean, Tasks}
  alias MishkaAutomation.Coding.Checks.{Found, Skips, Told}
  alias MishkaAutomation.{CodingSubmit, CodingTask, Plugins}
  alias MishkaAutomation.Evals.Findings

  @agent_lines 60
  # The places it is told, beside the lines.
  @places 20

  @doc "Keeps what the runner knows so far of `submit`, with its `task` loaded, and ends the round when it is over."
  @spec keep(CodingSubmit.t(), Told.t()) :: {:ok, CodingSubmit.t()} | {:error, term()}
  def keep(submit, %Told{} = told) do
    known = %{
      tree: told.tree,
      commits: told.commits,
      results: Enum.map(told.checks, &result/1),
      refused: for(one <- told.refused, do: %{"host" => plain(one.host), "times" => one.times})
    }

    case told.ended do
      nil ->
        Checks.act(submit, :hear, known)

      ended ->
        ended(submit, told, ended, %{known | results: judge(known.results, submit, ended)})
    end
  end

  defp ended(submit, told, ended, known),
    do: over(submit, Map.merge(known, decided(ended, told, submit, known)))

  # The runner keeps the last 100 lines a check printed, and no more than 50,000 bytes of them.
  @lines 100
  @bytes 40_000

  defp judge(results, submit, ended) do
    skips =
      if ended == "done", do: submit |> Checks.patch(nil) |> Skips.of(submit.wanted), else: %{}

    for one <- results, do: one |> with_skips(skips) |> judged(submit.task)
  end

  defp with_skips(%{"at" => "head", "key" => key} = one, skips) when is_map_key(skips, key) do
    stored =
      for found <- Enum.take(skips[key], Found.most()),
          do: Map.new(found, fn {name, value} -> {to_string(name), value} end)

    Map.put(one, "skips", stored)
  end

  defp with_skips(one, _skips), do: one

  defp judged(%{"at" => "head", "state" => "failed"} = one, task) do
    case rule?(one["key"]) and whole?(one["lines"]) and
           known?(found(one, task), one["key"], task.site_id) do
      true -> %{one | "state" => "passed", "why" => gettext("What it found is known.")}
      false -> one
    end
  end

  # The tool is content, but only because the change tells it to look away.
  defp judged(%{"state" => "passed", "skips" => skips} = one, task) do
    off = %{one | "state" => "failed", "lines" => []}

    case known?(found(off, task), one["key"], task.site_id) do
      true -> one
      false -> %{off | "why" => switched_off(skips)}
    end
  end

  defp judged(one, _task), do: one

  defp switched_off(skips) do
    {shown, more} = Enum.split(skips, 3)
    places = Enum.map(shown, &"#{&1["file"]}:#{&1["line"]}")

    gettext("The change adds a line that switches this check off, in {$places}. Take it out.",
      places: Enum.join(places ++ if(more == [], do: [], else: ["…"]), ", ")
    )
  end

  # What was cut off could be new.
  defp whole?(lines),
    do: length(lines) < @lines and Enum.sum_by(lines, &byte_size/1) < @bytes

  defp known?(found, key, site_id),
    do: length(found) < Found.most() and Findings.known?(found, key, site_id)

  # What is run for real, such as a test, is never known to fail.
  defp rule?(key), do: Enum.any?(Checks.all(), &(&1.key == key and &1.kind == :rule))

  defp found(%{"key" => key} = one, task) do
    for one <- Found.in_result(one, Checks.folder(task, key)) do
      %{
        id: Found.record(task.repository, one.file),
        place: Found.place(one),
        said: Found.said(one)
      }
    end
  end

  defp result(one) do
    %{
      "key" => one.key,
      "at" => one.at,
      "state" => one.state,
      "seconds" => one.seconds,
      "why" => one.why && plain(one.why),
      "lines" => Enum.map(one.lines, &plain/1)
    }
  end

  defp plain(text) do
    text
    |> String.replace_invalid()
    |> String.replace(~r/\e\[[0-9;?]*[A-Za-z]/, "")
    |> String.replace(~r/[^\P{C}\t]/u, "")
    |> Clean.text()
  end

  ## What it comes to

  defp decided("stopped", _told, _submit, _known), do: %{state: :closed}

  # Nothing was made of it: its commits do not fit, which its agent can mend.
  defp decided("no_result", %{fits: false} = told, _submit, _known),
    do: %{state: :failed, why: plain(told.why || "")}

  defp decided("no_result", told, _submit, _known),
    do: %{state: :no_result, why: plain(told.why || "")}

  defp decided("done", told, submit, known) do
    heads =
      for %{"at" => "head"} = one <- known.results, into: %{}, do: {one["key"], one["state"]}

    states = Enum.map(submit.wanted, &Map.get(heads, &1, "no_result"))

    cond do
      "failed" in states ->
        %{state: :failed, evidence: evidence(known.results)}

      "no_result" in states ->
        %{state: :no_result, why: unsaid(submit.wanted, known.results)}

      is_nil(told.tree) or told.commits != length(submit.subjects) ->
        %{
          state: :no_result,
          why: gettext("The checks ran on something else than what was handed in.")
        }

      true ->
        %{state: :passed, evidence: evidence(known.results)}
    end
  end

  # Which checks said nothing, and what the first of them lacked.
  defp unsaid(wanted, results) do
    said = for %{"at" => "head"} = one <- results, into: %{}, do: {one["key"], one}
    silent = Enum.reject(wanted, &(said[&1]["state"] == "passed"))
    names = Enum.map_join(silent, ", ", &label/1)

    case Enum.find_value(silent, &said[&1]["why"]) do
      nil -> gettext("{$names} said nothing.", names: names)
      why -> gettext("{$names} said nothing. {$why}", names: names, why: why)
    end
  end

  # Which check proves it is the one that ran on the first commit, too.
  defp evidence(results) do
    with %{"key" => key, "state" => before} <- Enum.find(results, &(&1["at"] == "first")),
         %{"state" => now} <- Enum.find(results, &(&1["at"] == "head" and &1["key"] == key)) do
      %{"before" => before, "after" => now, "first" => before == "failed" and now == "passed"}
    else
      _none -> nil
    end
  end

  ## The end

  @doc "Ends `submit`, with its `task` loaded, as `params` say, and moves the task on."
  @spec over(CodingSubmit.t(), map()) :: {:ok, CodingSubmit.t()} | {:error, term()}
  def over(%{task: task} = submit, params) do
    [CodingSubmit, CodingTask]
    |> Ash.transact(fn ->
      with {:ok, submit} <- Checks.act(submit, :finish, params),
           :ok <- move(task, submit),
           do: {:ok, submit}
    end)
    |> case do
      {:ok, {:ok, submit}} ->
        Checks.tell(:checked, submit, %{state: submit.state})
        {:ok, submit}

      {:error, error} ->
        {:error, error}
    end
  end

  defp move(%{state: :checking} = task, %{state: state} = submit) when state != :closed do
    with {:ok, _task} <- Tasks.act(task, :judge, next(state, task, submit)), do: :ok
  end

  defp move(_goes_on_without_it, _submit), do: :ok

  defp next(:passed, _task, submit),
    do: %{
      state: :done,
      stage: :review,
      text: gettext("All {$count} server checks passed", count: length(submit.wanted))
    }

  defp next(:failed, %{fix_round: round, rounds: rounds}, submit) when round < rounds,
    do: %{
      state: :writing,
      stage: :fix,
      fix_round: round + 1,
      text:
        gettext("{$failed}. Fix round {$round} of {$rounds} starts",
          failed: failed(submit),
          round: round + 1,
          rounds: rounds
        )
    }

  # Nobody takes over the task of a step, nor of a case on Evals: it ends with why.
  defp next(ended, %{kind: kind} = task, submit) when kind in [:step, :eval] do
    why =
      case ended do
        :failed when task.rounds > 0 ->
          gettext("{$failed}. It has no fix round left", failed: failed(submit))

        :failed ->
          failed(submit)

        :no_result ->
          gettext("The checks have no result: {$why}", why: submit.why)
      end

    %{state: :failed, stage: :checks, text: why, stopped_why: String.slice(why, 0, 300)}
  end

  defp next(:failed, %{rounds: rounds}, submit),
    do: %{
      state: :failed,
      stage: :checks,
      text:
        gettext("{$failed}. It stopped after {$rounds} fix rounds: a person takes over",
          failed: failed(submit),
          rounds: rounds
        )
    }

  defp next(:no_result, _task, submit),
    do: %{
      state: :failed,
      stage: :checks,
      text: gettext("The checks have no result: {$why}", why: submit.why)
    }

  @doc "One line on what failed in a round."
  @spec failed(CodingSubmit.t()) :: String.t()
  def failed(submit) do
    case failing(submit) do
      [] -> submit.why || ""
      keys -> gettext("Failed: {$names}", names: Enum.map_join(keys, ", ", &label/1))
    end
  end

  @doc "The keys of the checks that failed on the last commit."
  @spec failing(CodingSubmit.t()) :: [String.t()]
  def failing(submit),
    do: for(%{"at" => "head", "state" => "failed", "key" => key} <- submit.results, do: key)

  @doc "The name of the check `key`, or its key when it is not installed any more."
  @spec label(String.t()) :: String.t()
  def label(key), do: Enum.find_value(Checks.all(), key, &(&1.key == key && &1.label))

  ## What its agent is told

  @doc "What `tasks.submit` answers for a round that is over; `task` as it is now."
  @spec for_agent(CodingSubmit.t(), CodingTask.t()) :: map()
  def for_agent(%{state: :passed} = submit, task),
    do: %{result: "passed", checks: submit.wanted, next: passed(task)}

  def for_agent(%{state: :failed} = submit, %{state: :writing} = task) do
    %{
      result: "failed",
      why: submit.why,
      failed: said(submit, task),
      fix_rounds_left: max(task.rounds - task.fix_round, 0),
      next:
        gettext(
          "Fix it in a new commit on the same branch, then call tasks.submit to hand in again."
        )
    }
  end

  def for_agent(submit, over) do
    %{
      result: to_string(submit.state),
      why: submit.why,
      failed: said(submit, over),
      next: gettext("A person takes over. Do nothing more on this task.")
    }
  end

  defp passed(%{kind: :factory}),
    do:
      gettext("Every check passed. Do not push. The task is over, and a person goes on with it.")

  defp passed(%{kind: :eval}),
    do: gettext("Every check passed. Do not push. The task is over: do nothing more on it.")

  defp passed(_step) do
    gettext(
      "Every check passed. Do not push. A person decides: if they say yes to a pull request, tasks.list shows the task as yours with the state opening."
    )
  end

  defp said(submit, task) do
    for %{"at" => "head", "state" => state} = one when state != "passed" <- submit.results do
      %{
        check: one["key"],
        state: state,
        why: one["why"],
        hint: hint(one),
        found: one |> Found.in_result(Checks.folder(task, one["key"])) |> Enum.take(@places),
        lines: Enum.take(one["lines"], -@agent_lines)
      }
    end
  end

  defp hint(%{"key" => key, "state" => "failed", "lines" => lines}) do
    with {:ok, check} <- Plugins.fetch(:coding_checks, key),
         true <- function_exported?(check, :hint, 1),
         do: check.hint(lines),
         else: (_none -> nil)
  end

  defp hint(_no_result), do: nil
end
