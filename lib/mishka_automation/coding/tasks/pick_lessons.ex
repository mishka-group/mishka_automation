# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.PickLessons do
  @moduledoc """
  A coding task a person makes keeps the approved lessons of its project, its repository and the site that this
  person may read (`MishkaAutomation.Coding.Tasks.Lessons.by_hand/3`), and which repository it is among those of every
  code host (`repository_key`, `MishkaAutomation.Coding.Repositories.key_of/1`). One whose role opens no lessons makes
  the same task without them. One query, and one more for a task with a repository, before the task is written and only
  for a task that is valid.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Repositories
  alias MishkaAutomation.Coding.Tasks.Lessons

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    Changeset.before_action(changeset, fn changeset ->
      place = %{
        site_id: Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant,
        project_id: Changeset.get_attribute(changeset, :project_id)
      }

      key =
        [:connection_id, :repository]
        |> Map.new(&{&1, Changeset.get_attribute(changeset, &1)})
        |> Map.merge(place)
        |> Repositories.key_of()

      rows =
        place
        |> Map.put(:repository, key)
        |> Lessons.by_hand(actor, Map.take(changeset.context, [:shared]))

      changeset
      |> Changeset.force_change_attribute(:repository_key, key)
      |> Changeset.force_change_attribute(:lessons, rows)
    end)
  end
end
