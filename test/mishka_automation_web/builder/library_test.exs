# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.LibraryTest do
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Builder.{Library, Nodes}

  test "the AI steps have the board's names and order, and each can be added" do
    ai = Enum.filter(Library.steps(%{}), &(&1.section == "ai"))

    assert Enum.map(ai, & &1.label) ==
             [
               "Generate",
               "Extract",
               "Classify",
               "Answer from notes",
               "Agent",
               "Coding agent",
               "Give to a team",
               "Compare models"
             ]

    assert Enum.map(ai, & &1.icon) == ~w(spark list list book spark code users spark)

    refute Enum.any?(ai, & &1[:locked])
  end

  test "the library holds every offered step type in its family's section, in the families' order" do
    entries = Library.steps(%{})
    sections = entries |> Enum.map(& &1.section) |> Enum.dedup()

    assert sections ==
             Enum.filter(
               ~w(triggers ai logic actions messages people knowledge),
               &(&1 in sections)
             )

    assert %{section: "actions", section_label: "Actions"} =
             Enum.find(entries, &(&1[:type] == "http"))

    assert %{section: "messages", section_label: "Messages", icon: "mail"} =
             Enum.find(entries, &(&1[:type] == "cms.send_email"))

    assert %{section: "people"} = Enum.find(entries, &(&1[:type] == "approval"))
    assert %{section: "logic"} = Enum.find(entries, &(&1[:type] == "condition"))
    assert %{section: "logic", icon: "doc"} = Enum.find(entries, &(&1[:type] == "flow.log"))
    assert %{section: "messages", icon: "bell"} = Enum.find(entries, &(&1[:type] == "cms.notify"))

    assert ~w(cms.notify cms.send_email cms.send_message discord.send_message slack.send_message telegram.send_message) ==
             entries
             |> Enum.filter(&(&1.section == "messages"))
             |> Enum.map(& &1.type)
             |> Enum.sort()
  end

  test "the Triggers family sets how the workflow starts, pressed at once, never a step" do
    triggers = Enum.filter(Library.steps(%{}), &(&1.section == "triggers"))

    assert ~w(schedule webhook event chat) -- Enum.map(triggers, & &1[:trigger]) == []
    assert Enum.all?(triggers, &(&1.pick == false and not Map.has_key?(&1, :type)))
    assert %{label: "Schedule"} = Enum.find(triggers, &(&1[:trigger] == "schedule"))
    assert %{key: "trigger.start", label: "Add another start"} = List.last(triggers)
  end

  test "an entry carries the other names people know it by, for the search" do
    entries = Library.steps(%{})
    known = %{"http" => "webhook", "for_each" => "loop", "condition" => "if", "delay" => "sleep"}

    for {type, word} <- known do
      assert Enum.find(entries, &(&1[:type] == type)).words =~ word
    end

    assert Enum.find(entries, &(&1[:trigger] == "schedule")).words =~ "cron"
  end

  test "a card names its retries only when the step sets them itself" do
    step = %{"type" => "delay", "name" => "Cool down", "settings" => %{"seconds" => 60}}

    assert Library.line(step) == "Wait"
    assert Library.line(put_in(step, ["retry"], %{"max_attempts" => 3})) == "Wait · 2 retries"
    assert Library.line(put_in(step, ["retry"], %{"max_attempts" => 1})) == "Wait"
    assert Library.line(%{step | "settings" => %{}}) =~ "not set up yet"
  end

  test "the card of a step with skills names them, a coding agent's as an AI step's" do
    for {type, settings} <- [
          {"agent.session", %{"task" => "Name a city"}},
          {"ai.generate", %{"prompt" => "Name a city"}}
        ] do
      line = fn names ->
        settings = Map.put(settings, "skills", names)
        unmarked(Library.line(%{"type" => type, "name" => "Hand over", "settings" => settings}))
      end

      refute line.([]) =~ "skill"
      assert line.(["house-style"]) == line.([]) <> " · skill: house-style"
      assert line.(["house-style", "tone"]) == line.([]) <> " · skills: house-style, tone"
    end
  end

  test "a card still named as its type says what the type does, never the type's key" do
    for name <- ["Wait", "Cool down"] do
      line = Library.line(%{"type" => "delay", "name" => name, "settings" => %{"seconds" => 60}})
      refute line in [name, "delay"]
    end
  end

  test "the steps a group's rules make are not offered" do
    types = Enum.map(Library.steps(%{}), & &1[:type])
    refute "caught" in types
    refute "recover" in types
  end

  test "Fan out, For each and Join stay for a graph drawn by hand, and their hint says when to use them" do
    entries = Library.steps(%{})

    for type <- ~w(fan_out for_each join) do
      assert %{section: "logic", line: line} = Enum.find(entries, &(&1[:type] == type))
      assert line =~ "For most flows"
      assert line =~ "for drawing the graph by hand"
    end

    assert Library.by_hand_note("for_each") =~ "For each item"
    refute Enum.find(entries, &(&1[:type] == "condition")).line =~ "by hand"
    assert Library.by_hand_note("http") == nil
  end

  test "every entry carries its tile colours, its icon's path and its hint" do
    for entry <- Library.steps(%{}) do
      assert "var(--pb-" <> _ = entry.tile
      assert "var(--pb-" <> _ = entry.ink
      assert entry.svg =~ ~r/^[ML]/
      assert String.length(entry.line) > 0
    end
  end

  test "Run a Lua script is pressed, never dragged, and says why to a person who may not write Lua" do
    lua = fn ctx -> Enum.find(Library.steps(ctx), &(&1[:type] == "script.lua")) end
    sentence = MishkaAutomation.Resources.Validations.ScriptWriter.refusal()

    assert %{pick: false, locked: ^sentence, line: ^sentence, drag_tip: ^sentence} = lua.(%{})
    assert lua.(%{}).ink == "var(--pb-text-disabled)"

    writer = %{permissions: [%{name: "admin:dashboard:automation:script"}]}
    offered = lua.(%{actor: writer})
    refute Map.has_key?(offered, :locked)
    refute Map.has_key?(offered, :pick)
  end

  test "the families are plugins, the core's six first" do
    assert ~w(triggers ai logic actions messages people) ==
             :step_families |> Plugins.core() |> Enum.map(&Plugins.key(&1))
  end

  test "a step's dot follows the run drawn over it, and is gone when the run is hidden" do
    node = %{id: "fetch", label: "Fetch", line: "http", icon: "globe", tone: "action"}
    shown = %{shown?: true, run: %{id: "run"}, steps: %{"fetch" => :running}}

    assert render(node, shown) =~ ~s(data-state="running")
    assert render(%{node | id: "later"}, shown) =~ ~s(data-state="not_reached")
    refute render(node, %{shown | shown?: false}) =~ "data-state"
  end

  test "a group's grip is drawn only on a group that can be dragged: one on the canvas" do
    group = %{id: "main", label: "Main", parent: nil, data: %{"mode" => "in_order"}}

    assert render_component(&Nodes.group/1, container: group) =~ ~s(data-testid="group-grip")

    refute render_component(&Nodes.group/1, container: %{group | parent: "outer"}) =~
             ~s(data-testid="group-grip")
  end

  test "a group's mode badge says what the mode does and, inside another, whose step it is" do
    group = %{id: "share", label: "Share", parent: nil, data: %{"mode" => "together"}}

    badge = fn assigns ->
      Nodes
      |> Function.capture(:group, 1)
      |> render_component(assigns)
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=group-mode]")
    end

    top = badge.(container: group)

    assert LazyHTML.attribute(top, "title") == [
             "Runs its steps at the same time and waits for them."
           ]

    assert ["at the same time: Runs its steps" <> _] = LazyHTML.attribute(top, "aria-label")

    inner = badge.(container: %{group | parent: "main"}, inside: "New group 2")

    assert Enum.map(LazyHTML.attribute(inner, "title"), &unmarked/1) == [
             "Runs its steps at the same time and waits for them. Runs as one step of New group 2."
           ]
  end

  defp render(node, overlay),
    do: render_component(&Nodes.step/1, node: node, overlay: overlay)
end
