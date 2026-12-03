# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ForkDraft do
  @moduledoc """
  "Save as a copy" of a named draft (`MishkaAutomation.WorkflowDraft`'s `:fork`): the new draft
  takes the workflow and the draft of the one named by `:draft_id`, read in the action's own site,
  and its name is the first of "<name> copy", "<name> copy 2", … that the workflow has not used.
  A draft of another site is not found.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context),
    do: Changeset.before_action(changeset, &fork/1)

  defp fork(changeset) do
    id = Changeset.get_argument(changeset, :draft_id)

    changeset.resource
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one(tenant: changeset.tenant, authorize?: false)
    |> forked(changeset)
  end

  defp forked({:ok, %{} = source}, changeset) do
    Changeset.force_change_attributes(changeset, %{
      workflow_id: source.workflow_id,
      draft: source.draft,
      name: free_name(source, changeset)
    })
  end

  defp forked(_none, changeset),
    do:
      Changeset.add_error(changeset,
        field: :draft_id,
        message: gettext("That draft is gone.")
      )

  defp free_name(source, changeset) do
    taken =
      changeset.resource
      |> Ash.Query.filter(workflow_id == ^source.workflow_id)
      |> Ash.Query.select([:name])
      |> Ash.read!(tenant: changeset.tenant, authorize?: false)
      |> MapSet.new(& &1.name)

    [gettext("%{name} copy", name: source.name)]
    |> Stream.concat(Stream.map(2..99, &gettext("%{name} copy %{n}", name: source.name, n: &1)))
    |> Enum.find(&(not MapSet.member?(taken, &1)))
    |> Kernel.||(Ash.UUID.generate())
    |> String.slice(0, 60)
  end
end
