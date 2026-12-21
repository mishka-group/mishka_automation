# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CloseCapCard do
  @moduledoc """
  Closes the card that asks for a higher cap (`MishkaAutomation.Spend.CapCard`) once the cap is
  changed elsewhere: put after the change that clears `told:` (the period people were told in), with
  the `key:` the card names the record by. No query when nobody was told in the record's period.

      change {Changes.CloseCapCard, told: :held_told_for, key: "budget_id"}
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Spend.CapCard

  @impl true
  def change(changeset, opts, _context) do
    told? = Map.fetch!(changeset.data, opts[:told])
    cleared? = Ash.Changeset.get_attribute(changeset, opts[:told]) == nil

    case told? && cleared? do
      true ->
        Ash.Changeset.after_action(changeset, fn _changeset, record ->
          CapCard.close(record.site_id, opts[:key], record.id)
          {:ok, record}
        end)

      _never_told ->
        changeset
    end
  end
end
