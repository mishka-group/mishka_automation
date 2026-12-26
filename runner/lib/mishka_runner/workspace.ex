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

  alias MishkaRunner.Git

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

    # After the word `clone` the name is kept in the copy's own settings.
    copy =
      ["clone", "--quiet", "--no-checkout", "--template="] ++
        Git.named() ++ ["--", from.repository, half]

    with :ok <- git(copy, []),
         :ok <- git(["-C", half, "checkout", "--quiet", "-B", from.branch, from.base], Git.bare()) do
      File.rename!(half, work)
    end
  end

  defp git(args, env) do
    case Git.run(args, env) do
      {:ok, _said} -> :ok
      {:error, why} -> {:error, "Git could not copy the repository: #{why}"}
    end
  end

  @doc "How many commits are on top of the commit `base` in `work`."
  @spec commits(String.t(), String.t() | nil) :: non_neg_integer()
  def commits(_work, nil), do: 0

  def commits(work, base) do
    env = [{"GIT_NO_LAZY_FETCH", "1"}, {"GIT_ALLOW_PROTOCOL", ""}]

    with {:ok, said} <- Git.run(["-C", work, "rev-list", "--count", "#{base}..HEAD"], env),
         {count, ""} <- Integer.parse(said) do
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
