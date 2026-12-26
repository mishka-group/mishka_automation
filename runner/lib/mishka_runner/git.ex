# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Git do
  @moduledoc """
  Runs `git` on this machine, outside every box, as the machine's own user: with their login, and never
  with a question on the screen. No hook runs. What git says is answered without the login an address may
  hold.
  """

  alias MishkaRunner.Program

  @quiet ["-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false"]

  # A download that stands still for a minute has failed.
  @alive ["-c", "http.lowSpeedLimit=1", "-c", "http.lowSpeedTime=60"]

  @doc "Runs it with `args`. Answers what it printed, or the last thing it complained about."
  @spec run([String.t()], [{String.t(), String.t() | nil}]) ::
          {:ok, String.t()} | {:error, String.t()}
  def run(args, env \\ []) do
    case System.cmd("git", @quiet ++ @alive ++ args,
           stderr_to_stdout: true,
           env: [
             {"GIT_TERMINAL_PROMPT", "0"},
             {"GCM_INTERACTIVE", "never"},
             {"GIT_LFS_SKIP_SMUDGE", "1"},
             {"GIT_ALLOW_PROTOCOL", protocols()} | env
           ]
         ) do
      {said, 0} -> {:ok, String.trim(said)}
      {said, code} -> {:error, complaint(said) || "It ended with #{code}."}
    end
  end

  defp protocols, do: Application.get_env(:mishka_runner, :git_protocols, "https")

  # Its last line after a push only says that it failed; the one before it says why.
  defp complaint(said) do
    said
    |> String.replace(~r{(?<=://)[^/\s@]*@}, "")
    |> String.replace(~r/^error: failed to push some refs.*$/m, "")
    |> Program.last_line()
  end

  @doc """
  The name the commits of a task are made with, as arguments of `git`: never the one of the machine's user,
  and without one a first commit fails.
  """
  @spec named() :: [String.t()]
  def named, do: ["-c", "user.name=Mishka", "-c", "user.email=mishka@localhost"]

  @doc "The environment in which only the settings of the copy itself count, none of the machine or its user."
  @spec bare() :: [{String.t(), String.t() | nil}]
  def bare,
    do: [
      {"GIT_CONFIG_GLOBAL", "/dev/null"},
      {"GIT_CONFIG_NOSYSTEM", "1"},
      {"GIT_CONFIG_COUNT", nil},
      {"GIT_CONFIG_PARAMETERS", nil},
      {"GIT_ATTR_NOSYSTEM", "1"}
    ]
end
