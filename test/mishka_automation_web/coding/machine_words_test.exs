# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.MachineWordsTest do
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomationWeb.Coding.MachineWords

  doctest MachineWords

  test "the pill says when an agent called last, from a minute after it on; a runner calls all the time" do
    ago = &DateTime.add(DateTime.utc_now(), -&1, :second)
    agent = %{state: :connected, kind: :mcp, seen_at: ago.(5)}

    assert %{label: "Connected", pulse: "mk-pulse-g"} = MachineWords.state(agent)

    assert %{label: label, pulse: nil} = MachineWords.state(%{agent | seen_at: ago.(185)})
    assert unmarked(label) == "Last call 3 min. ago"

    assert %{label: "Connected"} =
             MachineWords.state(%{agent | kind: :runner, seen_at: ago.(185)})
  end

  test "a task says where it came from, with or without a repository" do
    task = %{repository: "octo-org/site", number: 12, source: "GitHub issue"}
    assert MachineWords.from(task) == "site · 12 · GitHub issue"
    assert MachineWords.from(%{task | source: nil}) == "site · 12"
    assert MachineWords.from(%{task | repository: nil}) == "GitHub issue"
    assert MachineWords.from(%{task | repository: nil, source: nil}) == "Made here"
  end
end
