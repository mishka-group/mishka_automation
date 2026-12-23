# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.DropTalk do
  @moduledoc """
  Deletes the talk with the assistant about a workflow (`MishkaAutomation.AssistantMessage`, #323)
  just before the workflow's own `DELETE`, in the same transaction. A talk is about a document of any
  editor kind, so the database holds no reference that would. One `DELETE`.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias MishkaAutomation.AssistantMessage

  @impl true
  def change(changeset, _opts, _context),
    do: Ash.Changeset.before_action(changeset, &drop/1)

  defp drop(%{data: workflow} = changeset) do
    AssistantMessage
    |> Ash.Query.filter(document_id == ^workflow.id)
    |> Ash.bulk_destroy!(:drop_with_document, %{},
      tenant: workflow.site_id,
      authorize?: false,
      strategy: :atomic
    )

    changeset
  end
end
