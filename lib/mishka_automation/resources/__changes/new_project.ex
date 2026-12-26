# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.NewProject do
  @moduledoc """
  A new workflow that names a new project (`new_project`) in place of picking one (`project_id`)
  makes that project with it, through `MishkaAutomation.Project`'s own `:create`: the person who
  makes the workflow is the project's first publisher, and the project's policies decide whether
  they may make one at all, so a person without the project area makes neither. A picked project
  wins over a name.

  The project is made just before the workflow's transaction (`Ash.Changeset.before_transaction/2`),
  in a transaction of its own, because its slug (`MishkaSlug.Change`, `unique_suffix: true`) is
  saved again as `name-2`, `name-3` when the first one is taken, and Postgres refuses that second
  save inside a transaction a unique error already aborted. A project the person may not make, or one
  whose name the site already has, refuses the workflow before it is written, and says so of
  `new_project`. The workflow's `:create` allows a nil `project_id` as input
  (`allow_nil_input`), since the project is only made when the action runs, and Ash still refuses a
  nil one before the insert; it also allows its project-role check to run after the insert
  (`allow_post_action_authorization? true`), which that check always passes here, because the
  maker is the new project's first publisher.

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
  def change(changeset, _opts, context) do
    project_id = Changeset.get_attribute(changeset, :project_id)
    name = Changeset.get_argument(changeset, :new_project)

    case {project_id, name} do
      {nil, name} when is_binary(name) and name != "" -> make(changeset, name, context)
      {nil, _none} -> first_of_site(changeset, Project.any?(changeset.tenant), context)
      _picked -> changeset
    end
  end

  defp first_of_site(changeset, false, context),
    do: make(changeset, Project.default_name(), context)

  defp first_of_site(changeset, true, _context), do: changeset

  defp make(changeset, name, context),
    do: Changeset.before_transaction(changeset, &with_project(&1, name, context))

  defp with_project(changeset, name, context) do
    opts = Ash.Context.to_opts(context, tenant: changeset.tenant)

    case MishkaAutomation.create_project(%{name: name}, opts) do
      {:ok, project} -> Changeset.force_change_attribute(changeset, :project_id, project.id)
      {:error, error} -> Changeset.add_error(changeset, of_new_project(error))
    end
  end

  # What is wrong with the project's name is wrong with the name typed for it, not with the workflow's.
  defp of_new_project(%{errors: errors} = error) when is_list(errors),
    do: %{error | errors: Enum.map(errors, &of_new_project/1)}

  defp of_new_project(%{field: :name} = error), do: %{error | field: :new_project}
  defp of_new_project(error), do: error
end
