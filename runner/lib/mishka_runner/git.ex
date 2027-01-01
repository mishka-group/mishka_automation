# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Git do
  @moduledoc """
  Runs `git` on this machine, outside every box, as the machine's own user: with their login, and never
  with a question on the screen. No hook runs. What git says is answered without the login an address may
  hold.

  A repository is reached over https only. The settings of the machine's user may send its address
  elsewhere (`insteadOf`), so `leaves_https?/1` asks git before there is any work.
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

  @doc """
  Whether git, with the settings of this machine's user, would fetch from the https address `repository` or push
  to it by another way than https. It asks nobody outside this machine.
  """
  @spec leaves_https?(String.t()) :: boolean()
  def leaves_https?(repository) do
    fetches =
      case run(["ls-remote", "--get-url", repository]) do
        {:ok, address} -> address
        {:error, _why} -> repository
      end

    not Enum.all?([fetches, pushes(repository) || fetches], &allowed?/1)
  end

  # Where a push goes when a setting of its own says so (`pushInsteadOf`): the longest beginning wins, as in git.
  defp pushes(repository) do
    with {:ok, said} <- run(["config", "--null", "--get-regexp", "^url\\..*\\.pushinsteadof$"]),
         [_ | _] = found <-
           for(
             setting <- String.split(said, "\0", trim: true),
             [key, start] <- [String.split(setting, "\n", parts: 2)],
             String.starts_with?(repository, start),
             do: {byte_size(start), key}
           ) do
      {_size, key} = Enum.max(found)
      key |> String.replace_prefix("url.", "") |> String.replace_suffix(".pushinsteadof", "")
    else
      _none -> nil
    end
  end

  defp allowed?(address) do
    case String.split(address, "://", parts: 2) do
      [way, _rest] -> way in String.split(protocols(), ":")
      _no_scheme -> false
    end
  end

  @doc "What a person reads when an address is not reached over https."
  @spec https_only() :: String.t()
  def https_only,
    do:
      "This runner reaches a repository over https only, and the git settings of this machine use another way for it (insteadOf)."

  # Its last line after a push only says that it failed; the one before it says why.
  defp complaint(said) do
    if said =~ ~r/^fatal: transport '.+' not allowed$/m, do: https_only(), else: last_line(said)
  end

  defp last_line(said) do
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
