# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CloseShares do
  @moduledoc """
  Ends the open share requests that go with a deleted project or memory (`of: :project`,
  `of: :memory`): those of its notes and those that ask to go into it. The database removes the
  requests with the record, but not their cards, which would wait in Decisions for an answer about
  nothing. So each is closed first, in the delete's own transaction, as archiving its note does
  (`MishkaAutomation.KnowledgeShareRequest :close`).
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.KnowledgeShareRequest

  @impl true
  def change(changeset, opts, _context),
    do: Changeset.before_action(changeset, &closed(&1, Keyword.fetch!(opts, :of)))

  defp closed(%{data: %{id: id, site_id: site_id}} = changeset, of) do
    KnowledgeShareRequest
    |> Ash.Query.filter(state == :open)
    |> going(of, id)
    |> Ash.bulk_update(:close, %{},
      tenant: site_id,
      authorize?: false,
      strategy: [:stream],
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} -> changeset
      %Ash.BulkResult{errors: errors} -> Changeset.add_error(changeset, errors)
    end
  end

  defp going(query, :project, id) do
    Ash.Query.filter(
      query,
      to_memory.project_id == ^id or note.project_id == ^id or note.memory.project_id == ^id
    )
  end

  defp going(query, :memory, id),
    do: Ash.Query.filter(query, to_memory_id == ^id or note.memory_id == ^id)
end
