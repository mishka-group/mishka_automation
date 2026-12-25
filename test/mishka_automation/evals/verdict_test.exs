# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.VerdictTest do
  @moduledoc "Which of an example's verdicts decide it."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Evals.Verdict

  doctest Verdict

  defp kept(check, status, must),
    do: %{"check" => check, "status" => status, "reason" => check, "must" => must, "try" => 1}

  test "a rule that may fail decides only where none must pass" do
    may = kept("may", "fail", false)
    assert %{reason: "must"} = Verdict.deciding([may, kept("must", "pass", true)])
    assert %{reason: "may"} = Verdict.deciding([may, kept("other", "pass", false)])
  end
end
