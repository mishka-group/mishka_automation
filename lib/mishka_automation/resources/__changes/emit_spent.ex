# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.EmitSpent do
  @moduledoc """
  After `MishkaAutomation.Usage :record`, in its transaction: a row written for the first time
  emits `:spent` (`MishkaAutomation.Spend.Signals`), which adds it to its day's line
  (`MishkaAutomation.UsageDay :add`). A row its key already held (the upsert answered
  `upsert_action: :update`, and changed nothing) emits nothing, so a call written twice counts
  once.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Spend.Signals

  @fields [
    :day,
    :kind,
    :workflow_id,
    :project_id,
    :person_id,
    :team_id,
    :provider,
    :provider_id,
    :model,
    :tokens_in,
    :tokens_out,
    :cache_read,
    :cache_write,
    :reasoning,
    :cost
  ]

  @impl true
  def change(changeset, _opts, _context),
    do: Ash.Changeset.after_action(changeset, &spent/2)

  defp spent(changeset, usage) do
    case Ash.Resource.get_metadata(usage, :upsert_action) do
      :update -> {:ok, usage}
      _inserted -> emit(changeset, usage)
    end
  end

  defp emit(changeset, usage) do
    spent = usage |> Map.take(@fields) |> Map.put(:unpriced_calls, unpriced(usage))

    case Ash.Signals.emit(changeset, Signals, :spent, spent) do
      :ok -> {:ok, usage}
      {:error, error} -> {:error, error}
    end
  end

  defp unpriced(%{cost_from: from}) when from in [:none, :partial], do: 1
  defp unpriced(_priced), do: 0
end
