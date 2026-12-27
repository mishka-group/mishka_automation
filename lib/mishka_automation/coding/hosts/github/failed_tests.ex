# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.FailedTests do
  @moduledoc """
  The names of the tests that failed, read out of the log of a build. Each test runner names them in
  its own line; those known are ExUnit, pytest, Jest, Vitest, Playwright, RSpec, PHPUnit, Go and
  Rust. The log of any other names none.

  A log is what the code of the repository printed, so a name is only text: it is cut and holds no
  control character.
  """

  @most 50
  @letters 200

  @doc """
  The tests `log` says failed, each once, in the order of the log, at most #{50}.

      iex> alias MishkaAutomation.Coding.Hosts.GitHub.FailedTests
      iex> FailedTests.names("2026-12-21T04:26:41.3620569Z   1) test adds two (ShopTest)\\n")
      ["adds two (ShopTest)"]
      iex> FailedTests.names("FAILED tests/test_cart.py::test_total - assert 1 == 2\\nok")
      ["tests/test_cart.py::test_total"]
      iex> FailedTests.names("Everything passed")
      []
  """
  @spec names(String.t()) :: [String.t()]
  def names(log) when is_binary(log) do
    runners = runners()

    log
    |> String.replace_invalid("")
    |> String.splitter(["\r\n", "\n"])
    |> Stream.map(&line/1)
    |> Stream.flat_map(&named(&1, runners))
    |> Stream.uniq()
    |> Enum.take(@most)
  end

  # GitHub writes the time before each line, and a runner may color it.
  defp line(line) do
    line
    |> String.replace(~r/\A\x{FEFF}?\d{4}-\d\d-\d\dT[\d:.]+Z /u, "")
    |> String.replace(~r/\e\[[0-9;]*[A-Za-z]/, "")
    |> String.replace(~r/[[:cntrl:]]/u, "")
    |> String.trim_trailing()
  end

  defp named(line, runners) do
    runners
    |> Enum.find_value([], fn runner -> Regex.run(runner, line, capture: :all_but_first) end)
    |> Enum.map(&(&1 |> String.trim() |> String.slice(0, @letters)))
  end

  defp runners do
    [
      # ExUnit
      ~r/\A\s*\d+\) (?:test|property|doctest) (.+ \([A-Z][\w.]*\))\z/u,
      # pytest
      ~r/\A(?:FAILED|ERROR) (\S+::.+?)(?: - .*)?\z/u,
      # Playwright
      ~r/\A\s*\d+\) (\[[^\]]+\] › .+?)[\s─]*\z/u,
      # Jest
      ~r/\A\s*● (.+ › .+)\z/u,
      # Vitest
      ~r/\A\s*(?:FAIL|×)\s+(\S+(?: \[[^\]]+\])? > .+?)(?: \d+ms)?\z/u,
      # RSpec
      ~r/\Arspec \S+ # (.+)\z/u,
      # PHPUnit
      ~r/\A\d+\) ([\w\\]+::\w+.*)\z/u,
      # Go
      ~r/\A\s*--- FAIL: (\S+) \(/u,
      # Rust
      ~r/\Atest (\S+) \.\.\. FAILED\z/u
    ]
  end
end
