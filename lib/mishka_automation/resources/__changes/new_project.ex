# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.NewProject do
  @moduledoc """
  A new workflow that names a new project (`new_project`) in place of picking one (`project_id`)
  makes that project with it, in the same transaction, through the `:project` relationship and
  `MishkaAutomation.Project`'s own `:create`: the person who makes the workflow is the project's
  first publisher, and the project's policies decide whether they may make one at all, so a person
  without the project area makes neither. A picked project wins over a name.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context) do
    project_id = Changeset.get_attribute(changeset, :project_id)
    name = Changeset.get_argument(changeset, :new_project)

    case {project_id, name} do
      {nil, name} when is_binary(name) and name != "" ->
        Changeset.manage_relationship(changeset, :project, %{name: name}, type: :create)

      _picked_or_none ->
        changeset
    end
  end
end
