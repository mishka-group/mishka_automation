# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Workspace do
  @moduledoc """
  The copy of the repository a task works in: a clone, on the branch the site named, at the commit it
  named. It is made with the git login of the machine's own user, before the agent starts.

  The agent may write anything into that copy, its git settings too, and this program reads it from
  outside the agent's box. So `commits/2` asks git only what needs no hook, no helper and no fetch.
  """

  alias MishkaRunner.Envelope

  @quiet ["-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false"]

  # A download that stands still for a minute has failed.
  @alive ["-c", "http.lowSpeedLimit=1", "-c", "http.lowSpeedTime=60"]

  @doc "Clones the repository of `envelope` into `work`, unless it is there already."
  @spec make(Envelope.t(), String.t()) :: :ok | {:error, String.t()}
  def make(envelope, work) do
    if File.dir?(Path.join(work, ".git")), do: :ok, else: clone(envelope, work)
  end

  # Made beside its place, so a clone that was cut off is never taken for a whole one.
  defp clone(envelope, work) do
    half = work <> ".half"
    File.rm_rf!(half)

    with :ok <- git(["clone", "--quiet", "--no-checkout", "--", envelope.repository, half]),
         :ok <- git(["-C", half, "checkout", "--quiet", "-B", envelope.branch, envelope.base]) do
      File.rename!(half, work)
    end
  end

  defp git(args) do
    case System.cmd("git", @quiet ++ @alive ++ args,
           stderr_to_stdout: true,
           env: [{"GIT_TERMINAL_PROMPT", "0"}, {"GIT_ALLOW_PROTOCOL", protocols()}]
         ) do
      {_said, 0} -> :ok
      {said, _code} -> {:error, "Git could not copy the repository: #{last_line(said)}"}
    end
  end

  defp protocols, do: Application.get_env(:mishka_runner, :git_protocols, "https")

  @doc "How many commits are on top of the commit `base` in `work`."
  @spec commits(String.t(), String.t()) :: non_neg_integer()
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

  @doc "The last line of `text` that says something."
  @spec last_line(String.t()) :: String.t()
  def last_line(text) do
    text
    |> String.replace_invalid()
    |> String.split("\n", trim: true)
    |> List.last("it said nothing")
    |> String.slice(0, 300)
  end
end
