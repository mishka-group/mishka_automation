# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Workspace do
  @moduledoc """
  The copy of the repository a task works in: a clone, on the branch the site named, at the commit it
  named. It is made with the git login of the machine's own user, before the agent starts. Only the fetch
  knows the settings of that user: the files are written without them, so no filter they name runs on what a
  stranger wrote (`git-lfs` is one; its files stay the pointers they are in the repository).

  The agent may write anything into that copy, its git settings too, and this program reads it from
  outside the agent's box. So `commits/2` asks git only what needs no hook, no helper and no fetch.
  """

  alias MishkaRunner.Program

  @quiet ["-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false"]

  # A download that stands still for a minute has failed.
  @alive ["-c", "http.lowSpeedLimit=1", "-c", "http.lowSpeedTime=60"]

  # Of all settings only those of the new copy itself count, which `git clone` wrote.
  @bare [
    {"GIT_CONFIG_GLOBAL", "/dev/null"},
    {"GIT_CONFIG_NOSYSTEM", "1"},
    {"GIT_CONFIG_COUNT", nil},
    {"GIT_CONFIG_PARAMETERS", nil},
    {"GIT_ATTR_NOSYSTEM", "1"}
  ]

  @typedoc "Where it comes from, the commit it starts at and the branch it is on."
  @type from :: %{
          :repository => String.t() | nil,
          :base => String.t() | nil,
          :branch => String.t() | nil,
          optional(atom()) => term()
        }

  @doc "Clones the repository of `from` into `work`, unless it is there already. Without one, `work` is an empty folder."
  @spec make(from(), String.t()) :: :ok | {:error, String.t()}
  def make(%{repository: nil}, work) do
    File.mkdir_p!(work)
    :ok
  end

  def make(from, work) do
    if File.dir?(Path.join(work, ".git")), do: :ok, else: clone(from, work)
  end

  # Made beside its place, so a clone that was cut off is never taken for a whole one.
  defp clone(from, work) do
    half = work <> ".half"
    remove(half)

    copy = ["clone", "--quiet", "--no-checkout", "--template=", "--", from.repository, half]

    with :ok <- git(copy, []),
         :ok <- git(["-C", half, "checkout", "--quiet", "-B", from.branch, from.base], @bare) do
      File.rename!(half, work)
    end
  end

  defp git(args, env) do
    case System.cmd("git", @quiet ++ @alive ++ args,
           stderr_to_stdout: true,
           env: [
             {"GIT_TERMINAL_PROMPT", "0"},
             {"GIT_LFS_SKIP_SMUDGE", "1"},
             {"GIT_ALLOW_PROTOCOL", protocols()} | env
           ]
         ) do
      {_said, 0} -> :ok
      {said, _code} -> {:error, "Git could not copy the repository: #{Program.last_line(said)}"}
    end
  end

  defp protocols, do: Application.get_env(:mishka_runner, :git_protocols, "https")

  @doc "How many commits are on top of the commit `base` in `work`."
  @spec commits(String.t(), String.t() | nil) :: non_neg_integer()
  def commits(_work, nil), do: 0

  def commits(work, base) do
    env = [{"GIT_NO_LAZY_FETCH", "1"}, {"GIT_ALLOW_PROTOCOL", ""}]

    with {said, 0} <-
           System.cmd("git", @quiet ++ ["-C", work, "rev-list", "--count", "#{base}..HEAD"],
             stderr_to_stdout: true,
             env: env
           ),
         {count, ""} <- said |> String.trim() |> Integer.parse() do
      count
    else
      _unreadable -> 0
    end
  end

  @doc """
  Removes `folder` with all in it. Programs of a repository leave folders behind that not even their
  owner may write to, so that right comes back first; it follows no link.
  """
  @spec remove(String.t()) :: :ok
  def remove(folder) do
    if File.dir?(folder) do
      System.cmd("chmod", ["-R", "u+rwX", folder], stderr_to_stdout: true)
      File.rm_rf(folder)
    end

    :ok
  end
end
