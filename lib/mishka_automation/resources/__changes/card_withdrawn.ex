# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CardWithdrawn do
  @moduledoc """
  Ends the card of an extension that needs no answer any more (`MishkaAutomation.Wait :withdraw`):
  it is `:cancelled` now, and says why under `"withdrawn"` of its `decision`
  (`MishkaAutomation.Decisions.Card.gone_text/1`), so Decisions shows it with the ended cards. An
  answer given a moment before wins.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context), do: Changeset.before_action(changeset, &ended/1)

  defp ended(%{data: card} = changeset) do
    withdrawn = %{"why" => Changeset.get_argument(changeset, :why)}

    Changeset.force_change_attributes(changeset, %{
      state: :cancelled,
      until: DateTime.utc_now(),
      decision: Map.put(card.decision || %{}, "withdrawn", withdrawn)
    })
  end
end
