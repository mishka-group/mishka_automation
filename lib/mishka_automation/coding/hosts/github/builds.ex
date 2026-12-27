# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.Builds do
  @moduledoc """
  What the builds of a repository (GitHub Actions) say of its tests, through one client
  (`MishkaAutomation.Coding.Hosts.GitHub.Api`): the tests that failed and passed on the same code
  (`flaky/3`). Nothing here writes.

  The same code is the same commit. A job of it that has both a build that failed and one that
  passed, because somebody ran it again or it ran for two events, is looked at: the log of the
  failed one names its tests (`MishkaAutomation.Coding.Hosts.GitHub.FailedTests`).

    * A failed job whose log names no test counts only when it passed later: a check of the world
      outside, such as an audit of packages, passes first and fails when the world changed.
    * A build of a copy of the repository is left out: its code, and so its names, are a stranger's.
    * It reads at most 300 builds, the jobs of 20 commits and the logs of 20 jobs; `all?` is
      false when there was more.
  """

  alias MishkaAutomation.Coding.Hosts.GitHub.{Api, FailedTests, Repository}

  @read 100
  @pages 3
  @commits 20
  @logs 20
  @log_bytes 20_000_000

  @typedoc """
  A test, or a job whose log names none (`test` nil, `step` the step of it that failed). It failed
  `failed` of `tries` builds of the same code; `url` is the last job that failed.
  """
  @type found :: %{
          test: String.t() | nil,
          job: String.t(),
          step: String.t() | nil,
          workflow: String.t(),
          failed: pos_integer(),
          tries: pos_integer(),
          commits: [String.t()],
          url: String.t()
        }

  @doc "The tests of the repository `key` that failed and passed on the same code since `since`, those that failed most first."
  @spec flaky(Api.client(), String.t(), DateTime.t()) ::
          {:ok, %{found: [found()], builds: non_neg_integer(), all?: boolean()}}
          | {:error, Api.failure()}
  def flaky(client, key, since) do
    with {:ok, path} <- Repository.path(key),
         {:ok, builds, every_build?} <- builds(client, path, key, since, 1, []),
         {suspects, more} = builds |> suspects() |> Enum.split(@commits),
         {:ok, jobs} <- each(suspects, &jobs(client, path, key, &1)),
         {failed, more_logs} = jobs |> unsteady() |> Enum.split(@logs),
         {:ok, found} <- each(failed, &tests(client, path, key, &1)) do
      {:ok,
       %{
         found: merged(found),
         builds: length(builds),
         all?: every_build? and more == [] and more_logs == []
       }}
    end
  end

  # What `ask` answers for each of `things`, in one list, up to the first failure.
  defp each(things, ask) do
    Enum.reduce_while(things, {:ok, []}, fn thing, {:ok, read} ->
      case ask.(thing) do
        {:ok, more} -> {:cont, {:ok, read ++ more}}
        {:error, failure} -> {:halt, {:error, failure}}
      end
    end)
  end

  ## The builds

  defp builds(client, path, key, since, page, read) do
    asked = [
      status: "completed",
      created: ">=" <> (since |> DateTime.truncate(:second) |> DateTime.to_iso8601()),
      per_page: @read,
      page: page
    ]

    case Api.get(client, path <> "/actions/runs", key, asked) do
      {:ok, %{body: %{"workflow_runs" => runs}}} when is_list(runs) ->
        builds = read ++ Enum.flat_map(runs, &build(&1, String.downcase(key)))

        case {length(runs) < @read, page == @pages} do
          {true, _last} -> {:ok, builds, true}
          {false, true} -> {:ok, builds, false}
          {false, false} -> builds(client, path, key, since, page + 1, builds)
        end

      other ->
        Repository.unread(other)
    end
  end

  defp build(
         %{
           "id" => id,
           "workflow_id" => workflow,
           "head_sha" => sha,
           "head_repository" => %{"full_name" => from}
         } = run,
         key
       ) do
    case String.downcase(from) == key do
      true ->
        [
          %{
            id: id,
            code: {workflow, sha},
            name: run["name"] || "",
            attempts: run["run_attempt"] || 1,
            state: state(run["conclusion"])
          }
        ]

      false ->
        []
    end
  end

  defp build(_gone, _key), do: []

  defp state("success"), do: :passed
  defp state(conclusion) when conclusion in ["failure", "timed_out"], do: :failed
  defp state(_skipped_or_stopped), do: :neither

  # The builds of each commit that ran more than once, or failed here and passed there.
  defp suspects(builds) do
    builds
    |> Enum.group_by(& &1.code)
    |> Map.values()
    |> Enum.filter(fn same ->
      states = Enum.map(same, & &1.state)
      Enum.any?(same, &(&1.attempts > 1)) or (:failed in states and :passed in states)
    end)
    |> Enum.sort_by(fn same -> same |> Enum.map(& &1.id) |> Enum.max() end, :desc)
  end

  ## Their jobs

  defp jobs(client, path, key, builds) do
    builds
    |> Enum.filter(&(&1.attempts > 1 or &1.state != :neither))
    |> each(&jobs(client, path, key, &1, 1, []))
  end

  defp jobs(client, path, key, build, page, read) do
    address = "#{path}/actions/runs/#{build.id}/jobs"

    case Api.get(client, address, key, filter: "all", per_page: @read, page: page) do
      {:ok, %{body: %{"jobs" => jobs}}} when is_list(jobs) ->
        read = read ++ Enum.flat_map(jobs, &job(&1, build))

        case length(jobs) < @read or page == @pages do
          true -> {:ok, read}
          false -> jobs(client, path, key, build, page + 1, read)
        end

      other ->
        Repository.unread(other)
    end
  end

  defp job(%{"id" => id, "name" => name, "conclusion" => conclusion} = job, build) do
    case state(conclusion) do
      :neither ->
        []

      state ->
        [
          %{
            id: id,
            code: build.code,
            name: name,
            workflow: build.name,
            state: state,
            at: job["completed_at"] || "",
            url: job["html_url"] || "",
            step: step(job["steps"])
          }
        ]
    end
  end

  defp job(_other, _build), do: []

  defp step(steps) when is_list(steps),
    do: Enum.find_value(steps, &(state(&1["conclusion"]) == :failed && &1["name"]))

  defp step(_none), do: nil

  # The failed jobs that passed on the same code too, with how often it was tried and whether a
  # later one passed.
  defp unsteady(jobs) do
    jobs
    |> Enum.group_by(&{&1.code, &1.name})
    |> Map.values()
    |> Enum.flat_map(fn same ->
      {failed, passed} = Enum.split_with(same, &(&1.state == :failed))

      for job <- failed,
          passed != [],
          do:
            Map.merge(job, %{
              tries: length(same),
              later?: Enum.any?(passed, &(&1.at > job.at))
            })
    end)
    |> Enum.sort_by(& &1.at, :desc)
  end

  ## Their tests

  # A log GitHub keeps no more names no test; that it may not be read at all is a failure.
  defp tests(client, path, key, job) do
    case Api.text(client, "#{path}/actions/jobs/#{job.id}/logs", key, @log_bytes) do
      {:ok, log} -> {:ok, log |> FailedTests.names() |> of_job(job)}
      {:error, %{status: status} = failure} when status in [401, 403, 429] -> {:error, failure}
      {:error, _no_log} -> {:ok, of_job([], job)}
    end
  end

  defp of_job([], %{later?: true} = job), do: [Map.put(job, :test, nil)]
  defp of_job([], _outside), do: []
  defp of_job(names, job), do: Enum.map(names, &Map.merge(job, %{test: &1, step: nil}))

  # A part of a suite holds other tests on another commit, so a test is known by its own name.
  defp merged(found) do
    found
    |> Enum.group_by(&{&1.workflow, &1.test || {:job, &1.name}})
    |> Map.values()
    |> Enum.map(fn [last | _older] = same ->
      codes = Enum.uniq_by(same, &{&1.code, &1.name})

      %{
        test: last.test,
        job: last.name,
        step: last.step,
        workflow: last.workflow,
        failed: length(same),
        tries: Enum.sum_by(codes, & &1.tries),
        commits: codes |> Enum.map(&elem(&1.code, 1)) |> Enum.uniq(),
        url: last.url
      }
    end)
    |> Enum.sort_by(&{-&1.failed, &1.test || &1.job})
  end
end
