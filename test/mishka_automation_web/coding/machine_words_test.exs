# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.MachineWordsTest do
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Coding.MachineWords

  doctest MachineWords

  test "a task says where it came from, with or without a repository" do
    task = %{repository: "octo-org/site", number: 12, source: "GitHub issue"}
    assert MachineWords.from(task) == "site · 12 · GitHub issue"
    assert MachineWords.from(%{task | source: nil}) == "site · 12"
    assert MachineWords.from(%{task | repository: nil}) == "GitHub issue"
    assert MachineWords.from(%{task | repository: nil, source: nil}) == "Made here"
  end
end
