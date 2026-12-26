# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.WorkflowNotArchived do
  @moduledoc """
  A person adds, changes and removes no trigger of an archived workflow, as the workflow itself is
  changed by nobody until it is restored. The engine's own actions, and a test, which starts nothing
  then (`MishkaAutomation.Resources.Changes.StartRun`), are not held to it.

  It is one read of the workflow, made as the action runs (`before_action?: true`), so asking whether
  a person may do it reads nothing.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Workflow

  @impl true
  def validate(changeset, _opts, _context) do
    id = Ash.Changeset.get_attribute(changeset, :workflow_id)
    site_id = Ash.Changeset.get_attribute(changeset, :site_id) || changeset.tenant

    Workflow
    |> Ash.Query.filter(id == ^id and state == :archived)
    |> Ash.exists?(tenant: site_id, authorize?: false)
    |> case do
      true ->
        {:error,
         field: :workflow_id,
         message:
           dgettext(
             "errors",
             "Its workflow is archived. Restore the workflow to change its triggers."
           )}

      false ->
        :ok
    end
  end
end
