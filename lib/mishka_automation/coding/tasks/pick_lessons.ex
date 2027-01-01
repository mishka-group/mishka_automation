# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.PickLessons do
  @moduledoc """
  A coding task a person makes keeps the approved lessons of its project, its repository and the site that this
  person may read (`MishkaAutomation.Coding.Tasks.Lessons.by_hand/3`). One whose role opens no lessons makes the same
  task without them. One query, before the task is written and only for a task that is valid.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Tasks.Lessons

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    Changeset.before_action(changeset, fn changeset ->
      place = %{
        site_id: Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant,
        project_id: Changeset.get_attribute(changeset, :project_id),
        repository: Changeset.get_attribute(changeset, :repository)
      }

      rows = Lessons.by_hand(place, actor, Map.take(changeset.context, [:shared]))
      Changeset.force_change_attribute(changeset, :lessons, rows)
    end)
  end
end
