# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Advance do
  @moduledoc """
  The body of a run's `:advance` job: `MishkaAutomation.Engine.Advance.run/2` moves the run as far
  as it can go, then this action writes where it stopped.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      attributes = MishkaAutomation.Engine.Advance.run(changeset.data, context.actor)
      Ash.Changeset.force_change_attributes(changeset, attributes)
    end)
  end
end
