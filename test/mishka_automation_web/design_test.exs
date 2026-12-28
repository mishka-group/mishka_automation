# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.DesignTest do
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Design.Icons

  test "every entry of every vocabulary has words and whole colour classes" do
    entries =
      Enum.map(Design.workflow_states(), &Design.workflow_state/1) ++
        Enum.map(Design.run_states(), &Design.run_state/1) ++
        Enum.map(Design.step_kinds(), &Design.step_kind/1) ++
        Enum.map(Design.levels(), &Design.level/1) ++
        Enum.map(Design.card_kinds(), &Design.card_kind/1) ++
        Enum.map(Design.trigger_kinds(), &Design.trigger_kind/1)

    assert length(entries) == 40

    for entry <- entries do
      assert is_binary(entry.label) and entry.label != ""
      assert entry.bg =~ ~r/^bg-\[#[0-9a-f]{6}\]$/
      assert entry.fg =~ ~r/^text-(\[#[0-9a-f]{6}\]|white)$/
      assert entry.dot =~ ~r/^bg-\[#[0-9a-f]{6}\]$/
      assert entry.border =~ ~r/^border-\[#[0-9a-f]{6}\]$/
    end
  end

  test "one label for one state: no two workflow states share their words" do
    labels = Enum.map(Design.workflow_states(), &Design.workflow_state(&1).label)
    assert labels == Enum.uniq(labels)
  end

  test "only what is happening now moves" do
    moving =
      for s <- Design.workflow_states(), Design.workflow_state(s).pulse, do: s

    assert moving == [:waiting, :running]
    assert Design.run_state(:run).pulse == "mk-pulse-i"
    refute Design.run_state(:ok).pulse
  end

  test "every kind and trigger icon is a design icon" do
    icons =
      Enum.map(Design.step_kinds(), &Design.step_kind(&1).icon) ++
        Enum.map(Design.trigger_kinds(), &Design.trigger_kind(&1).icon)

    for icon <- icons, do: assert(Icons.path(icon), "missing design icon #{icon}")
  end

  test "the icon set is the design's 86, the map's zoom-out minus, the answer's reply and the sort's arrow; an unknown name has no path" do
    assert length(Icons.names()) == 89
    assert Icons.path("reply") =~ ~r/^M/
    assert Icons.path("bolt") =~ ~r/^M/
    assert Icons.path("no-such-icon") == nil
  end
end
