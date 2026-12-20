# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeSpacePurge do
  @moduledoc """
  The end of a `MishkaAutomation.KnowledgeSpace`:

    * with `retire: true` (`:turn_off`, `:master_turn_off`), it is retired: search stops reading
      it on every node once the transaction commits, and its vectors are queued for deletion
      `purge_after_seconds` later (`MishkaAutomation.Knowledge.Embedding.purge_later/1`);
    * else (`:purge`, its job), its vectors are deleted in one statement and `purged_at` is set.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias MishkaAutomation.Knowledge.{Embedding, Spaces}
  alias MishkaAutomation.KnowledgeVector

  @impl true
  def change(changeset, opts, _context) do
    case opts[:retire] do
      true ->
        changeset
        |> Ash.Changeset.force_change_attributes(%{
          state: :retired,
          retired_at: DateTime.utc_now()
        })
        |> Ash.Changeset.after_transaction(fn
          _changeset, {:ok, space} ->
            Spaces.forget(space.site_id)
            Embedding.purge_later(space)
            {:ok, space}

          _changeset, error ->
            error
        end)

      _purge ->
        Ash.Changeset.before_action(changeset, &purged/1)
    end
  end

  defp purged(%{data: space} = changeset) do
    %Ash.BulkResult{status: :success} =
      KnowledgeVector
      |> Ash.Query.filter(space_id == ^space.id)
      |> Ash.bulk_destroy(:drop, %{},
        tenant: space.site_id,
        authorize?: false,
        strategy: :atomic,
        return_errors?: true
      )

    Ash.Changeset.force_change_attribute(changeset, :purged_at, DateTime.utc_now())
  end
end
