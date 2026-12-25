# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Check.Run do
  @moduledoc """
  Runs the checks of what an agent handed in (`MishkaRunner.Check.Work`), one after the other.

  1. The commits are made from the patch (`MishkaRunner.Handed`). The tree of the last one is what was
     checked, and it is read before anything of the repository runs.
  2. The setup runs once.
  3. Each check runs on the files as they were committed: what the one before changed is put back. The
     history is read-only for a check, so it cannot change what the next one sees.

  A check **passes** or **fails** by its exit code. It has **no result** when it could not say
  anything: its tool is missing, its time was up, its memory or its room on the disk was used up, the box did
  not start.
  Nothing without a result counts as passed.

  The setup and the checks reach the hosts the work lists, through a door that is open for as long as
  the round (`MishkaRunner.Door`). What they asked for besides is told as `refused`. Git reaches
  nothing. A machine that has no way out for them has no result to tell.
  """

  import MishkaRunner.Handed,
    only: [git: 0, left: 1, nothing: 3, seconds_of_git: 1, step: 3, step: 4]

  alias MishkaRunner.{Box, Check, Door, Handed, Home, Program}

  @typedoc """
  `tell` is called with all that is known so far, each time there is more, and `wrap` makes the box of a step
  (`c:MishkaRunner.Box.wrap/2`).
  """
  @type job :: %{
          work: Check.Work.t(),
          shared: map(),
          name: String.t(),
          box: module(),
          wrap: (Box.command(), Box.place() -> Box.command()),
          folder: String.t(),
          until: integer(),
          tell: (map() -> term())
        }

  @doc """
  Runs it all. Answers the last of what is known, with how it `ended`: `done`, or `no_result` and why.
  `fits` is false when the patch does not fit its commit: that is the agent's to put right.
  """
  @spec run(job()) :: map()
  def run(job) do
    case door(job) do
      {:ok, nil} -> go(job, nil)
      {:ok, door} -> job |> Map.put(:door, door_folder(job)) |> go(door)
      {:error, why} -> no_result(why)
    end
  end

  defp door(%{work: %{hosts: []}}), do: {:ok, nil}

  defp door(%{work: work, shared: shared} = job) do
    folder = Home.folder!(door_folder(job))

    case Door.start_link(folder: folder, hosts: work.hosts, find: shared.find) do
      {:ok, door} -> {:ok, door}
      :ignore -> {:error, "The way out of the box could not be made on this machine."}
    end
  end

  defp go(job, door) do
    with {:ok, made} <- Handed.make(job),
         told = %{"tree" => made.tree, "commits" => made.commits, "checks" => []},
         tell(job, door, told),
         :ok <- set_up(job) do
      job
      |> planned(made)
      |> Enum.reduce(told, &checked(job, door, &1, &2))
      |> Map.merge(%{"ended" => "done", "why" => nil})
      |> Map.merge(refused(door))
    else
      {:does_not_fit, why} -> why |> no_result() |> Map.put("fits", false)
      {:error, why} -> why |> no_result() |> Map.merge(refused(door))
    end
  end

  defp no_result(why), do: %{"ended" => "no_result", "why" => why}

  defp tell(job, door, told), do: job.tell.(Map.merge(told, refused(door)))

  defp refused(nil), do: %{}

  defp refused(door) do
    case Door.refused(door) do
      [] -> %{}
      refused -> %{"refused" => refused}
    end
  end

  defp set_up(%{work: work} = job) do
    Enum.reduce_while(work.setup, :ok, fn line, :ok ->
      case step(job, "exec 2>&1\n" <> line, left(job)) do
        %{code: 0} -> {:cont, :ok}
        result -> {:halt, {:error, not_set_up(line, result, job)}}
      end
    end)
  end

  defp not_set_up(line, result, job) do
    last = result.lines |> Enum.join("\n") |> Program.last_line()
    "The setup did not work: #{line}. #{last || nothing(result.code, 0, job)}"
  end

  # The check that must fail on the first commit alone, then all of them on the last.
  defp planned(%{work: work}, made) do
    for(check <- work.checks, check.key == work.first, do: {"first", made.first, check}) ++
      for check <- work.checks, do: {"head", made.last, check}
  end

  defp checked(job, door, {at, commit, check}, told) do
    started = System.monotonic_time(:millisecond)
    {state, why, lines} = result(job, commit, check)

    one = %{
      "key" => check.key,
      "at" => at,
      "state" => state,
      "seconds" => div(System.monotonic_time(:millisecond) - started, 1_000),
      "why" => why,
      "lines" => lines
    }

    told = Map.update!(told, "checks", &(&1 ++ [one]))
    tell(job, door, told)
    told
  end

  defp result(job, commit, check) do
    seconds = min(check.seconds, left(job))

    with :ok <- put_back(job, commit),
         :ok <- there(job, check.needs, seconds) do
      %{code: code, lines: lines} = step(job, "exec 2>&1\n" <> check.run, seconds)
      verdict(code, nothing(code, seconds, job), lines)
    else
      {:error, why} -> {"no_result", why, []}
    end
  end

  defp verdict(0, _why, lines), do: {"passed", nil, lines}
  defp verdict(_code, nil, lines), do: {"failed", nil, lines}
  defp verdict(_code, why, lines), do: {"no_result", why, lines}

  defp put_back(job, commit) do
    seconds = seconds_of_git(job)
    line = "#{git()} reset --hard --quiet #{commit} && #{git()} clean -ffdq"

    case step(job, line, seconds, closed: [], door: nil) do
      %{code: 0} -> :ok
      %{code: code} -> {:error, nothing(code, seconds, job) || "The files could not be put back."}
    end
  end

  defp there(_job, nil, _seconds), do: :ok

  defp there(job, needs, seconds) do
    if step(job, needs, seconds).code == 0,
      do: :ok,
      else: {:error, "This repository does not have what the check needs."}
  end

  defp door_folder(job), do: Path.join(job.folder, "door")
end
