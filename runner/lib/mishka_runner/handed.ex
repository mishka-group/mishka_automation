# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Handed do
  @moduledoc """
  Makes commits of what an agent handed in, for the checks of it (`MishkaRunner.Check.Run`) and for its push
  (`MishkaRunner.Push`):

  1. The repository is cloned at the commit the work started from, outside the box.
  2. The patch comes from the site and must have the size and the hash the site signed.
  3. In the box, `git am` makes its commits. The same patch on the same commit makes the same ones, with the
     same hashes, each time.

  Nothing of the repository runs meanwhile, and git reaches nothing from the box.
  """

  alias MishkaRunner.{Box, Program, Site, Step, Workspace}

  @git "git -c safe.directory='*' -c core.hooksPath=/dev/null"
  @most_minutes_of_git 2

  @typedoc "`name` is the one its boxes are found by, `door` the folder of a door that is open, `until` the second it must end."
  @type job :: %{
          required(:work) => map(),
          required(:shared) => map(),
          required(:name) => String.t(),
          required(:box) => module(),
          required(:wrap) => (Box.command(), Box.place() -> Box.command()),
          required(:folder) => String.t(),
          required(:until) => integer(),
          optional(atom()) => term()
        }

  @type made :: %{
          tree: String.t(),
          last: String.t(),
          commits: non_neg_integer(),
          first: String.t()
        }

  @doc "The git of a box, for a shell line."
  @spec git() :: String.t()
  def git, do: @git

  @doc "The most seconds git gets for one thing in the box of `job`."
  @spec seconds_of_git(job()) :: integer()
  def seconds_of_git(job), do: min(@most_minutes_of_git * 60, left(job))

  @doc "Makes the commits. Answers the tree of the last, its hash, how many there are and the first."
  @spec make(job()) :: {:ok, made()} | {:does_not_fit | :error, String.t()}
  def make(job) do
    with :ok <- clone(job),
         {:ok, patch} <- patch(job),
         do: made(job, patch)
  end

  defp clone(%{work: work} = job) do
    for name <- [:work, :home], do: Workspace.remove(folders(job)[name])
    File.mkdir_p!(folders(job).home)

    Workspace.make(
      %{repository: work.repository, base: work.base, branch: "check"},
      folders(job).work
    )
  end

  defp patch(%{work: work, shared: shared}) do
    asks = Map.take(work, [:task, :attempt, :round])

    with {:ok, patch} <- Site.patch(shared.pairing, asks, work.patch.bytes, shared.http) do
      if Base.encode16(:crypto.hash(:sha256, patch), case: :lower) == work.patch.sha256,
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

    seconds = seconds_of_git(job)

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

  @doc "Runs one shell line in the box of `job`. `opts`: `:closed`, `:door` and `:input` of the place and the step."
  @spec step(job(), String.t(), integer(), keyword()) :: Step.result()
  def step(job, line, seconds, opts \\ []) do
    Step.run(line, %{
      box: job.box,
      wrap: job.wrap,
      place: %{
        owner: job.shared.owner,
        work: job.name,
        folders: folders(job),
        closed: Keyword.get(opts, :closed, [{:work, ".git"}]),
        env: [],
        door: Keyword.get(opts, :door, job[:door])
      },
      folder: job.folder,
      grace: job.shared.grace,
      seconds: seconds,
      input: Keyword.get(opts, :input, "")
    })
  end

  @doc "Why an exit code says nothing about the work, or nil when it does."
  @spec nothing(Step.code(), integer(), job()) :: String.t() | nil
  def nothing(:time_is_up, seconds, _job) when seconds <= 0,
    do: "The time for all of it was used up."

  def nothing(:time_is_up, seconds, _job), do: "It did not end in #{seconds} seconds."

  def nothing(:full, _seconds, _job),
    do: "It wrote more than this machine keeps for one piece of work."

  def nothing(125, _seconds, job), do: "The box did not start.#{complaint(job)}"

  def nothing(code, _seconds, _job) when code in [126, 127],
    do: "The box does not have the program this check runs."

  def nothing(137, _seconds, _job),
    do: "It was ended, most likely because it used up the box's memory."

  def nothing(_code, _seconds, _job), do: nil

  defp complaint(job) do
    case Program.last_error(job.folder) do
      nil -> ""
      said -> " " <> said
    end
  end

  @doc "Its folders: the copy of the repository and the home of what runs."
  @spec folders(job()) :: %{work: String.t(), home: String.t()}
  def folders(job),
    do: %{work: Path.join(job.folder, "work"), home: Path.join(job.folder, "home")}

  @doc "The seconds that are left."
  @spec left(job()) :: integer()
  def left(job), do: job.until - System.os_time(:second)
end
