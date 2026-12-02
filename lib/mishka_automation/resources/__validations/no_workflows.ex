# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.NoWorkflows do
  @moduledoc """
  Refuses to delete a project that still has workflows: they must be moved first. It counts every
  workflow of the project, also the ones the person deleting it may not see, so it reads without
  authorization: a hidden workflow still belongs to the project.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  @impl true
  def validate(changeset, _opts, _context) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(project_id == ^changeset.data.id)
    |> Ash.exists?(tenant: changeset.tenant, authorize?: false)
    |> empty()
  end

  defp empty(false), do: :ok

  defp empty(true),
    do: {:error, field: :id, message: gettext("Move its workflows to another project first.")}
end
