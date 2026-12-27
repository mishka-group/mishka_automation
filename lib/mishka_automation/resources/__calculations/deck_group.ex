# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.DeckGroup do
  @moduledoc """
  Which group of the waiting deck a card stands in for the person `person_id`, the first that fits:

  | Group | The card |
  |---|---|
  | 1 | was given to the person |
  | 2 | is one that somebody waits for right now: a call through the MCP hub, a coding agent that asks, or a caller the run has not answered yet (`"caller"` on the card, `MishkaAutomation.Decisions.Card`) |
  | 3 | ends by itself at a time; the one that ends soonest stands first |
  | 4 | has no end, such as a note that asks to be shared |
  | 5 | is one the person can only end, whichever of the others it would be: a call about somebody else's own note, or a note that is gone (`MishkaAutomation.Decisions.Audience.ends_only/1`) |

  The database answers it, so the deck is sorted by it in its own query
  (`MishkaAutomation.Resources.Preparations.DeckOrder`).
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Decisions.Audience

  @impl true
  def expression(_opts, %{arguments: %{person_id: id}}) do
    expr(
      cond do
        ^Audience.ends_only(Audience.person(id, nil)) -> 5
        not is_nil(given_to_id) and given_to_id == ^id -> 1
        purpose == :hub -> 2
        fragment("coalesce(? ->> 'extension' = ?, false)", decision, ^Coding.plugin()) -> 2
        fragment("coalesce(? ->> 'caller' = 'true', false)", decision) -> 2
        not is_nil(until) -> 3
        true -> 4
      end
    )
  end
end
