# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.DesignTest do
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Design.Icons

  @vocabularies [
    {:workflow_state, Design.workflow_states()},
    {:run_state, Design.run_states()},
    {:step_kind, Design.step_kinds()},
    {:level, Design.levels()},
    {:card_kind, Design.card_kinds()},
    {:trigger_kind, Design.trigger_kinds()}
  ]

  test "every entry of every vocabulary has words and whole colour classes" do
    for {fun, keys} <- @vocabularies, key <- keys do
      entry = apply(Design, fun, [key])

      assert is_binary(entry.label) and entry.label != "", "#{fun}(#{inspect(key)}) has no label"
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

    assert moving == [:wait, :run]
    assert Design.run_state(:run).pulse == "mk-pulse-i"
    refute Design.run_state(:ok).pulse
  end

  test "every kind and trigger icon is a design icon" do
    for {fun, keys} <- [step_kind: Design.step_kinds(), trigger_kind: Design.trigger_kinds()],
        key <- keys do
      icon = apply(Design, fun, [key]).icon
      assert Icons.path(icon), "#{fun}(#{inspect(key)}) names a missing icon #{icon}"
    end
  end

  test "the icon set is the design's 86, and an unknown name has no path" do
    assert length(Icons.names()) == 86
    assert Icons.path("bolt") =~ ~r/^M/
    assert Icons.path("no-such-icon") == nil
  end
end
