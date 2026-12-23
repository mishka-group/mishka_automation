# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BulkGo do
  @moduledoc """
  Once its job has claimed a bulk work (`MishkaAutomation.BulkWork`'s `:go`), does its rows
  (`MishkaAutomation.Bulk.Walk.run/1`). The action holds no transaction: each row has its own.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context),
    do:
      Ash.Changeset.after_transaction(changeset, fn
        _changeset, {:ok, work} -> {:ok, MishkaAutomation.Bulk.Walk.run(work)}
        _changeset, held -> held
      end)
end
