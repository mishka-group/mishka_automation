# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.AdvanceBranch do
  @moduledoc """
  The body of a branch's `:advance` job: `MishkaAutomation.Engine.Branches.advance/2` walks its
  cursor. Every move it makes (start, progress, park, finish) is its own guarded action, so this
  one writes nothing itself.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      _answer = MishkaAutomation.Engine.Branches.advance(changeset.data, context.actor)
      changeset
    end)
  end
end
