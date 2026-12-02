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

  The first workflow of a site, made with neither, makes the site's default project,
  `MishkaAutomation.Project.default_name/0` ("General"), the same way: Automation's first use on a
  site is what gives it a project, whoever or whatever makes that workflow (the New workflow form, a
  template, the API). Once the site has a project, a workflow with neither is refused as before,
  because `project_id` is required.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Project

  @impl true
  def change(changeset, _opts, _context) do
    project_id = Changeset.get_attribute(changeset, :project_id)
    name = Changeset.get_argument(changeset, :new_project)

    case {project_id, name} do
      {nil, name} when is_binary(name) and name != "" -> make(changeset, name)
      {nil, _none} -> first_of_site(changeset, Project.any?(changeset.tenant))
      _picked -> changeset
    end
  end

  defp first_of_site(changeset, false), do: make(changeset, Project.default_name())
  defp first_of_site(changeset, true), do: changeset

  defp make(changeset, name),
    do: Changeset.manage_relationship(changeset, :project, %{name: name}, type: :create)
end
