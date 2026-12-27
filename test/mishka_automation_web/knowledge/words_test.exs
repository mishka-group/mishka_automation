# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Knowledge.WordsTest do
  @moduledoc "The words the Knowledge pages say about a note, a memory, an item and a scope (#233, #234, #239)."

  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Knowledge.{Sections, Words}
  alias MishkaAutomationWeb.Templates.KnowledgeWaitingItems

  doctest Words

  test "a person's own fresh note reads as private; the other states as the board says" do
    assert Words.state(%{state: :fresh, scope: :personal}).label =~ "Private"
    assert Words.state(%{state: :fresh, scope: :site}).label == "Fresh"
    assert Words.state(%{state: :old, scope: :site}).label == "Marked old"
  end

  test "an agent and its key are named on the note its person alone reads, and on no other" do
    note = %{
      added_through: :agent,
      added_in_run_id: nil,
      added_by_text: "Mona",
      added_by_agent: "Claude Code (access key prices)",
      scope: :personal
    }

    said = &(&1 |> Words.kept_by() |> String.replace(~r/[\x{2068}\x{2069}]/u, ""))
    assert said.(note) == "Claude Code (access key prices) as Mona"
    assert said.(%{note | scope: :site}) == "an agent as Mona"
    assert said.(%{note | added_by_agent: nil}) == "an agent as Mona"
  end

  test "a memory's note count reads in words" do
    assert Words.notes(0) == "no notes yet"
    assert Words.notes(nil) == "no notes yet"
    assert Words.notes(1) == "1 note"
  end

  test "a linked memory's page count reads in words" do
    assert Words.pages(nil) == "no pages yet"
    assert Words.pages(1) == "1 page"
    assert Words.pages(3912) == "3,912 pages"
  end

  test "a linked memory's Notes say its pages are searched where they are" do
    system = %{label: "Mishka Document", linked: true}

    said = Sections.linked_text(%{system: system, pages: 318})
    assert said =~ "Mishka Document"
    assert said =~ "Its 318 pages are searched where they are, and are not listed as notes."

    assert Sections.linked_text(%{system: system, pages: 0}) =~ "once they are indexed"
  end

  test "an item says why it waits or failed" do
    assert KnowledgeWaitingItems.why(%{state: :failed, failure: "It holds an email address."}) ==
             "It holds an email address."

    assert KnowledgeWaitingItems.why(%{state: :failed, failure: nil}) == "It could not be indexed"
    assert KnowledgeWaitingItems.why(%{state: :stale}) == "It is indexed in a moment"
  end

  test "a personal note's scope is the person's alone" do
    assert Words.scope_line(%{scope: :personal}) == "Yours alone"
    assert Words.scope_name(:workflow) == "Workflow"
  end
end
