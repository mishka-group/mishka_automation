# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Check.Run do
  @moduledoc """
  Runs the checks of what an agent handed in (`MishkaRunner.Check.Work`), one after the other.

  1. The repository is cloned at the commit the work started from, outside the box.
  2. The patch comes from the site and must have the size and the hash the site signed.
  3. In the box, `git am` makes its commits. The tree of the last one is what was checked, and it is
     read before anything of the repository runs.
  4. The setup runs once.
  5. Each check runs on the files as they were committed: what the one before changed is put back. The
     history is read-only for a check, so it cannot change what the next one sees.

  A check **passes** or **fails** by its exit code. It has **no result** when it could not say
  anything: its tool is missing, its time was up, its memory or its room on the disk was used up, the box did
  not start.
  Nothing without a result counts as passed.

  The setup and the checks reach the hosts the work lists, through a door that is open for as long as
  the round (`MishkaRunner.Door`). What they asked for besides is told as `refused`. Git reaches
  nothing. A machine that has no way out for them has no result to tell.
  """

  alias MishkaRunner.{Box, Check, Door, Home, Program, Site, Step, Workspace}

  @git "git -c safe.directory='*' -c core.hooksPath=/dev/null"
  @most_minutes_of_git 2

  @typedoc """
  `tell` is called with all that is known so far, each time there is more, and `wrap` makes the box of a step
  (`c:MishkaRunner.Box.wrap/2`).
  """
  @type job :: %{
          work: Check.Work.t(),
          shared: map(),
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
      {:ok, door} -> job |> Map.put(:door, door) |> go()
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

  defp go(job) do
    with :ok <- clone(job),
         {:ok, patch} <- patch(job),
         {:ok, made} <- made(job, patch),
         told = %{"tree" => made.tree, "commits" => made.commits, "checks" => []},
         tell(job, told),
         :ok <- set_up(job) do
      job
      |> planned(made)
      |> Enum.reduce(told, &checked(job, &1, &2))
      |> Map.merge(%{"ended" => "done", "why" => nil})
      |> Map.merge(refused(job))
    else
      {:does_not_fit, why} -> why |> no_result() |> Map.put("fits", false)
      {:error, why} -> why |> no_result() |> Map.merge(refused(job))
    end
  end

  defp no_result(why), do: %{"ended" => "no_result", "why" => why}

  defp tell(job, told), do: job.tell.(Map.merge(told, refused(job)))

  defp refused(%{door: nil}), do: %{}

  defp refused(%{door: door}) do
    case Door.refused(door) do
      [] -> %{}
      refused -> %{"refused" => refused}
    end
  end

  defp clone(%{work: work} = job) do
    for name <- [:work, :home], do: Workspace.remove(folders(job)[name])
    File.mkdir_p!(folders(job).home)

    Workspace.make(
      %{repository: work.repository, base: work.base, branch: "check"},
      folders(job).work
    )
  end

  defp patch(%{work: work, shared: shared} = job) do
    asks = Map.take(work, [:task, :attempt, :round])

    with {:ok, patch} <- Site.patch(shared.pairing, asks, work.patch.bytes, shared.http) do
      if Base.encode16(:crypto.hash(:sha256, patch), case: :lower) == job.work.patch.sha256,
        do: {:ok, patch},
        else: {:error, "What came is not what was handed in: its hash is another one."}
    end
  end

  defp made(%{work: work} = job, patch) do
    line = """
    #{@git} -c user.name=check -c user.email=check@localhost am --quiet --committer-date-is-author-date &&
    #{@git} rev-parse 'HEAD^{tree}' HEAD &&
    #{@git} rev-list --count #{work.base}..HEAD &&
    #{@git} rev-list --reverse #{work.base}..HEAD | head -n 1
    """

    seconds = min(@most_minutes_of_git * 60, left(job))

    case step(job, line, seconds, input: patch, closed: [], door: nil) do
      %{code: 0, lines: [tree, last, commits, first]} ->
        {:ok, %{tree: tree, last: last, commits: String.to_integer(commits), first: first}}

      %{code: code} ->
        case nothing(code, seconds, job) do
          nil -> {:does_not_fit, does_not_fit(job)}
          why -> {:error, why}
        end
    end
  end

  defp does_not_fit(job),
    do: "What was handed in does not fit the commit it was made for.#{complaint(job)}"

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

  defp checked(job, {at, commit, check}, told) do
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
    tell(job, told)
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
    seconds = min(@most_minutes_of_git * 60, left(job))
    line = "#{@git} reset --hard --quiet #{commit} && #{@git} clean -ffdq"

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

  # Why an exit code says nothing about the work, or nil when it does.
  defp nothing(:time_is_up, seconds, _job) when seconds <= 0,
    do: "The time for all checks was used up."

  defp nothing(:time_is_up, seconds, _job), do: "It did not end in #{seconds} seconds."

  defp nothing(:full, _seconds, _job),
    do: "It wrote more than this machine keeps for one piece of work."

  defp nothing(125, _seconds, job), do: "The box did not start.#{complaint(job)}"

  defp nothing(code, _seconds, _job) when code in [126, 127],
    do: "The box does not have the program this check runs."

  defp nothing(137, _seconds, _job),
    do: "It was ended, most likely because it used up the box's memory."

  defp nothing(_code, _seconds, _job), do: nil

  defp complaint(job) do
    case Program.last_error(job.folder) do
      nil -> ""
      said -> " " <> said
    end
  end

  defp step(job, line, seconds, opts \\ []) do
    Step.run(line, %{
      box: job.box,
      wrap: job.wrap,
      place: %{
        owner: job.shared.owner,
        work: Check.name(job.work.task),
        folders: folders(job),
        closed: Keyword.get(opts, :closed, [{:work, ".git"}]),
        env: [],
        door: Keyword.get(opts, :door, job.door && door_folder(job))
      },
      folder: job.folder,
      grace: job.shared.grace,
      seconds: seconds,
      input: Keyword.get(opts, :input, "")
    })
  end

  defp folders(job),
    do: %{work: Path.join(job.folder, "work"), home: Path.join(job.folder, "home")}

  defp door_folder(job), do: Path.join(job.folder, "door")

  defp left(job), do: job.until - System.os_time(:second)
end
