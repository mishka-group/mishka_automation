# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CloseWaits do
  @moduledoc """
  When a run is cancelled, its open waits close (`MishkaAutomation.Wait`'s `:close`), so no timer
  or late decision wakes a run that has stopped. It runs in the cancel's own transaction, with
  AshOban's private context, since `:close` is the engine's own.
  """

  use Ash.Resource.Change

  require Ash.Query

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, run ->
      opts = [actor: context.actor, tenant: run.site_id, context: %{private: %{ash_oban?: true}}]

      MishkaAutomation.Wait
      |> Ash.Query.filter(run_id == ^run.id and state == :open)
      |> Ash.bulk_update!(:close, %{}, Keyword.merge(opts, strategy: [:atomic, :stream]))

      {:ok, run}
    end)
  end
end
