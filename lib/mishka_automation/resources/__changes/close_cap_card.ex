# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CloseCapCard do
  @moduledoc """
  Closes the card that asks for a higher cap (`MishkaAutomation.Spend.CapCard`) once the cap is
  changed elsewhere: put after the change that clears `told:` (the period people were told in), with
  the `key:` the card names the record by, or on the action that deletes the record. No query when
  the change does not clear it.

      change {Changes.CloseCapCard, told: :held_told_for, key: "budget_id"}
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Spend.CapCard

  @impl true
  def change(changeset, opts, _context) do
    case cleared?(changeset, opts[:told]) do
      true ->
        Ash.Changeset.after_action(changeset, fn _changeset, record ->
          CapCard.close(record.site_id, opts[:key], record.id)
          {:ok, record}
        end)

      false ->
        changeset
    end
  end

  defp cleared?(%{action_type: :destroy}, _told), do: true
  defp cleared?(%{attributes: attributes}, told), do: Map.fetch(attributes, told) == {:ok, nil}
end
