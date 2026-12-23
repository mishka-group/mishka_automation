# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeRetry do
  @moduledoc """
  Try again on a failed `MishkaAutomation.KnowledgeItem`: refuses any other ("Only an item that
  failed can be tried again."), marks it stale with its failure cleared, keeps the person's
  `index_private` answer (`private: true` is one, "Index it anyway"), and queues its `:index` job once the row is written, in the same
  transaction.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def change(%{data: %{state: :failed}} = changeset, opts, _context) do
    changeset
    |> Ash.Changeset.force_change_attributes(%{
      state: :stale,
      failure: nil,
      failed_at: nil,
      stale_at: DateTime.utc_now(),
      index_private:
        opts[:private] == true or Ash.Changeset.get_argument(changeset, :index_private) == true
    })
    |> Ash.Changeset.after_action(fn _changeset, item ->
      AshOban.run_trigger(item, :index, tenant: item.site_id)
      {:ok, item}
    end)
  end

  def change(changeset, _opts, _context),
    do:
      Ash.Changeset.add_error(changeset,
        field: :state,
        message: gettext("Only an item that failed can be tried again.")
      )
end
