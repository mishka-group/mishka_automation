# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KeepTwentyDrafts do
  @moduledoc """
  A workflow keeps at most 20 named drafts (`MishkaAutomation.WorkflowDraft`), as the page
  editor's drafts do: after a new one is written, in the same transaction, the oldest past the
  20th (by when each was last written) are deleted. One read of the ids past the 20th and one
  delete, only when there are any.
  """

  use Ash.Resource.Change

  require Ash.Query

  @keep 20

  @doc "How many named drafts a workflow keeps."
  @spec keep() :: pos_integer()
  def keep, do: @keep

  @impl true
  def change(changeset, _opts, _context),
    do: Ash.Changeset.after_action(changeset, &prune/2)

  defp prune(changeset, draft) do
    over =
      draft.__struct__
      |> Ash.Query.filter(workflow_id == ^draft.workflow_id)
      |> Ash.Query.sort(updated_at: :desc, id: :desc)
      |> Ash.Query.offset(@keep)
      |> Ash.Query.select([:id])
      |> Ash.read!(tenant: changeset.tenant, authorize?: false)
      |> Enum.map(& &1.id)

    pruned(over, draft, changeset)
  end

  defp pruned([], draft, _changeset), do: {:ok, draft}

  defp pruned(ids, draft, changeset) do
    draft.__struct__
    |> Ash.Query.filter(id in ^ids)
    |> Ash.bulk_destroy!(:pruned, %{},
      tenant: changeset.tenant,
      authorize?: false,
      strategy: [:atomic, :stream],
      notify?: true,
      return_errors?: true
    )

    {:ok, draft}
  end
end
