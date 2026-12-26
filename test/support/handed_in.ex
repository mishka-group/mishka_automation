# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HandedIn do
  @moduledoc """
  Commits as an agent hands them in: made with git in a folder of the test, and written with the
  very command the site gives an agent (`MishkaAutomation.Coding.Checks.Patch.command/1`).

      dir |> HandedIn.repository!() |> HandedIn.commit!("Test", %{"test/a_test.exs" => "..."})
  """

  import ExUnit.Assertions, only: [assert: 2]

  alias MishkaAutomation.Coding.Checks.Patch

  @who ~w(-c user.name=Agent -c user.email=agent@example.com -c commit.gpgsign=false)

  @doc "A repository in `dir` with one commit, the base, that holds `files`."
  def repository!(dir, files \\ %{"README.md" => "Shop\n"}) do
    git!(dir, ~w(init --quiet --initial-branch=main))
    commit!(dir, "Start", files)
    File.write!(Path.join(dir, ".git/base"), head(dir))
    dir
  end

  @doc "One more commit: `files` by path, nil for one that is removed."
  def commit!(dir, message, files) do
    for {path, text} <- files do
      file = Path.join(dir, path)

      case text do
        nil ->
          File.rm!(file)

        text ->
          File.mkdir_p!(Path.dirname(file))
          File.write!(file, text)
      end
    end

    git!(dir, ~w(add --all))
    git!(dir, ["commit", "--quiet", "--allow-empty", "-m", message])
    dir
  end

  @doc "The commit the work starts from."
  def base(dir), do: dir |> Path.join(".git/base") |> File.read!()

  @doc """
  What the agent sends: everything after the base. Only what git writes to its output, as the agent's
  pipe sends it: a line git warns with would stand between two changes and make the patch another one.
  """
  def patch!(dir) do
    ["git" | args] = dir |> base() |> Patch.command() |> String.split(" ")
    {bytes, 0} = System.cmd("git", @who ++ args, cd: dir)
    bytes
  end

  @doc "The commit `dir` is at."
  def head(dir), do: dir |> git!(~w(rev-parse HEAD)) |> String.trim()

  @doc "The hash of its tree."
  def tree(dir), do: dir |> git!(["rev-parse", "HEAD^{tree}"]) |> String.trim()

  @doc "Runs git in `dir`."
  def git!(dir, args) do
    {out, status} = System.cmd("git", @who ++ args, cd: dir, stderr_to_stdout: true)
    assert status == 0, "git #{Enum.join(args, " ")}: #{out}"
    out
  end
end
