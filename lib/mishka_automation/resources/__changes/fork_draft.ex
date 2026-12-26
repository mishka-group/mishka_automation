# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ForkDraft do
  @moduledoc """
  "Save as a copy" of a named draft (`MishkaAutomation.WorkflowDraft`'s `:fork`): the new draft
  takes the draft of the one named by `:draft_id`, in the workflow `:workflow_id` (the one open in
  the builder), and its name is the first of "<name> copy", "<name> copy 2", … that the workflow
  has not used.

  The source is read as the action's actor, in the action's own site and only among
  `:workflow_id`'s drafts: a draft of another workflow or another site, or one the actor may not
  read, is "gone", and nothing is written. The copy is checked by the resource's create policy
  against `:workflow_id`, so writing it needs the editor role there.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.{Draft, Helpers}

  @impl true
  def change(changeset, _opts, context),
    do:
      changeset
      |> Helpers.foreseen(&fork(&1, context))
      |> Changeset.before_action(&fork(&1, context))

  defp fork(changeset, context) do
    id = Changeset.get_argument(changeset, :draft_id)
    workflow_id = Changeset.get_attribute(changeset, :workflow_id)

    changeset.resource
    |> Ash.Query.filter(id == ^id and workflow_id == ^workflow_id)
    |> Ash.read_one(Ash.Context.to_opts(context, tenant: changeset.tenant))
    |> forked(changeset)
  end

  defp forked({:ok, %{} = source}, changeset) do
    changeset
    |> Draft.refuse_keys(source.draft)
    |> Changeset.force_change_attributes(%{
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

    [plain("default", gettext_noop("{$name} copy"), name: source.name)]
    |> Stream.concat(
      Stream.map(
        2..99,
        &plain("default", gettext_noop("{$name} copy {$n}"), name: source.name, n: &1)
      )
    )
    |> Enum.find(&(not MapSet.member?(taken, &1)))
    |> Kernel.||(Ash.UUID.generate())
    |> String.slice(0, 60)
  end
end
