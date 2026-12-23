# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.GatherEvents do
  @moduledoc """
  The job of a trigger that gathers events (`MishkaAutomation.Trigger :gather`): it starts the runs
  over what waits (`MishkaAutomation.Triggers.Gather.drain/2`) and keeps when the trigger last
  started one.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Triggers.Gather

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.before_action(changeset, fn %{data: trigger} = changeset ->
      case Gather.drain(trigger, Changeset.get_argument(changeset, :last_look)) do
        {:ok, 0} ->
          changeset

        {:ok, _runs} ->
          Changeset.force_change_attribute(changeset, :last_fired_at, DateTime.utc_now())
      end
    end)
  end
end
