# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule Mix.Tasks.MishkaAutomation.Ai.Record do
  @shortdoc "Records real model answers as the fixtures CI replays"

  @moduledoc """
  Records the answers of real model providers once, as the fixtures the recorded tests replay on
  CI with no key (`test/fixtures/ai/`, `docs/ai.md` "Conformance"):

  ```bash
  MISHKA_AI_TEST_ENV=/path/outside/every/repo/ai-test.env mix mishka_automation.ai.record
  ```

  It runs the recorded tests (`test/mishka_automation/ai/*_recorded_test.exs`, or the files
  given) with `MISHKA_AI_RECORD=1`, so each of their calls is forwarded once to the real
  provider, at most the budget each file sets, and its fixture is written again with every key,
  session id and account id cut out (`MishkaAutomation.Test.AIStandIn`). Only the providers whose
  key the env file holds are recorded; the others keep their fixtures.

  It refuses an env file inside the project, and it never prints a value of the file: it hands
  the tests the file's path only. Dev and test only: it runs `mix test`.
  """

  use Mix.Task

  @recorded "test/mishka_automation/ai/*_recorded_test.exs"

  @impl Mix.Task
  def run(args) do
    {program, arguments, env} = args |> files() |> command(System.get_env("MISHKA_AI_TEST_ENV"))

    case System.cmd(program, arguments, env: env, into: IO.binstream(), stderr_to_stdout: true) do
      {_output, 0} -> :ok
      {_output, status} -> Mix.raise("The recording run ended with status #{status}.")
    end
  end

  @doc """
  The command the task runs for the test `files` and the env file at `path`:
  `{"mix", ["test" | files], env}`, `env` naming the file's path, never a value of it. Raises
  when `path` is not set, or names a file inside the project (`File.cwd!/0`).
  """
  @spec command([String.t()], String.t() | nil) ::
          {String.t(), [String.t()], [{String.t(), String.t()}]}
  def command(_files, path) when path in [nil, ""],
    do:
      Mix.raise(
        "Set MISHKA_AI_TEST_ENV to the env file of real keys, kept outside every repository."
      )

  def command(files, path) do
    env_file = MishkaAutomation.Test.AI.env_path!(path, File.cwd!())

    {"mix", ["test" | files],
     [{"MIX_ENV", "test"}, {"MISHKA_AI_RECORD", "1"}, {"MISHKA_AI_TEST_ENV", env_file}]}
  end

  defp files([]), do: @recorded |> Path.wildcard() |> Enum.sort()
  defp files(given), do: given
end
