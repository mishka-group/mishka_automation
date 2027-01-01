# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.NoteScopeTest do
  @moduledoc """
  The pure parts of a note (#230): the ids each scope needs and keeps, a version's number, and
  the moves of its state machine.
  """

  use ExUnit.Case, async: true

  alias MishkaAutomation.Knowledge.NoteScope
  alias MishkaAutomation.KnowledgeNote

  doctest NoteScope

  test "every scope needs only ids it keeps, and keeps nothing outside the scope ids" do
    for scope <- NoteScope.scopes() do
      # What a lesson is about stays with it wherever it is, so it is no id of its place.
      assert NoteScope.needs(scope) -- [:about_repository | NoteScope.keeps(scope)] == []
      assert NoteScope.keeps(scope) -- NoteScope.ids() == []
    end
  end

  test "a version's number goes up by one from none" do
    assert Enum.scan(1..4, nil, fn _step, number -> NoteScope.next_version(number) end) ==
             [1, 2, 3, 4]
  end

  test "the state machine's moves" do
    moves = fn state -> AshStateMachine.possible_next_states(%KnowledgeNote{state: state}) end

    assert Enum.sort(moves.(:fresh)) == [:fresh, :needs_approval, :old]
    assert Enum.sort(moves.(:needs_approval)) == [:fresh, :needs_approval, :old]
    assert Enum.sort(moves.(:old)) == [:fresh, :needs_approval]
    assert moves.(:archived) == []

    assert AshStateMachine.possible_next_states(%KnowledgeNote{state: :fresh}, :mark_old) == [
             :old
           ]

    assert AshStateMachine.possible_next_states(%KnowledgeNote{state: :old}, :approve) == []

    assert Enum.sort(AshStateMachine.Info.state_machine_all_states(KnowledgeNote)) ==
             [:archived, :fresh, :needs_approval, :old]
  end
end
