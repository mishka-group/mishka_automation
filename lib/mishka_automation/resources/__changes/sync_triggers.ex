# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SyncTriggers do
  @moduledoc """
  As a workflow goes live (`:publish`, `:restore`), its builder trigger card is copied onto its
  builder row (`MishkaAutomation.Triggers.sync/1`), in the same transaction: a publish that cannot
  keep its trigger is refused.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.after_action(changeset, fn _changeset, workflow ->
      case MishkaAutomation.Triggers.sync(workflow) do
        :ok -> {:ok, workflow}
        {:error, error} -> {:error, error}
      end
    end)
  end
end
