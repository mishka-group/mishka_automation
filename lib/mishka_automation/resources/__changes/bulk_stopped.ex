# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BulkStopped do
  @moduledoc """
  The rows a stopped bulk work (`MishkaAutomation.BulkWork`'s `:stop`) had not reached are
  `not_reached`, with "It was stopped before its turn.", in one statement of the stop's own transaction. The stop
  has the work's row first, as each row's own transaction has, so none is done meanwhile.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Bulk.Walk
  alias MishkaAutomation.BulkRow

  @engine %{private: %{ash_oban?: true}}

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.after_action(fn _changeset, work ->
      %Ash.BulkResult{status: :success} =
        BulkRow
        |> Ash.Query.filter(work_id == ^work.id and state == :waiting)
        |> Ash.bulk_update(
          :mark,
          %{state: :not_reached, why: gettext("It was stopped before its turn.")},
          context: @engine,
          strategy: [:atomic],
          return_errors?: true
        )

      {:ok, work}
    end)
    |> Ash.Changeset.after_transaction(fn
      _changeset, {:ok, work} -> {:ok, Walk.finished(work)}
      _changeset, refused -> refused
    end)
  end
end
