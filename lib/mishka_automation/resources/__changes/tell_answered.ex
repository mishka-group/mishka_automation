# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.TellAnswered do
  @moduledoc """
  Tells `"automation:decision:answered"` once a card's answer is kept
  (`MishkaAutomation.Decisions.Answered`): after the commit, so no plugin can undo an answer or
  hold the run it wakes. An answer that was refused tells nothing.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Decisions.Answered

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_transaction(changeset, fn
      _changeset, {:ok, card} -> {:ok, Answered.tell(card, context.actor)}
      _changeset, refused -> refused
    end)
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
