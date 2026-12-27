# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.DeckGroup do
  @moduledoc """
  Which group of the waiting deck a card stands in for the person `person_id` of `person_site_id` (nil
  for a master), the first that fits, the last two before the others:

  | Group | The card |
  |---|---|
  | 1 | was given to the person, and is marked Urgent |
  | 2 | was given to the person |
  | 3 | is marked Urgent (`MishkaAutomation.StepType.Human`) |
  | 4 | is one that somebody waits for right now: a call through the MCP hub, a coding agent that asks, or a caller the run has not answered yet (`"caller"` on the card, `MishkaAutomation.Decisions.Card`) |
  | 5 | ends by itself at a time; the one that ends soonest stands first |
  | 6 | has no end, such as a note that asks to be shared |
  | 7 | is one the person can only end, whichever of the others it would be: a call about somebody else's own note, or a note that is gone (`ends_only/1` and `note_gone/0` of `MishkaAutomation.Decisions.Audience`) |
  | 8 | is one the person can only read, such as a call that acts as a master, for a site's admin, or a question they asked themselves (`only_reads/1`) |

  With `ends?: true` it is when the card ends instead (`deck_end`), for one of group 5, nil for any other:
  no agent's card is one, so what tells those apart is left out.

  The database answers it, so the deck is sorted by it in its own query
  (`MishkaAutomation.Resources.Preparations.DeckOrder`).
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Decisions.Audience

  @impl true
  def expression(opts, %{arguments: %{person_id: id} = arguments}) do
    person = Audience.person(id, arguments[:person_site_id])

    case opts[:ends?] do
      true -> ends(person, id)
      _the_group -> group(person, id)
    end
  end

  defp group(person, id) do
    expr(
      cond do
        ^Audience.only_reads(person) -> 8
        ^only_ends(person) -> 7
        ^given(id) -> if(urgent, do: 1, else: 2)
        urgent -> 3
        true -> ^by_its_time()
      end
    )
  end

  defp by_its_time do
    expr(
      cond do
        purpose == :hub or ^waited_for() -> 4
        not is_nil(until) -> 5
        true -> 6
      end
    )
  end

  defp only_ends(person),
    do: expr(^Audience.ends_only(person) or ^Audience.note_gone())

  defp ends(person, id) do
    expr(
      if not (urgent or purpose == :hub or ^waited_for() or ^given(id) or ^Audience.barred(person) or
                ^Audience.note_gone()),
         do: until
    )
  end

  defp given(id), do: expr(not is_nil(given_to_id) and given_to_id == ^id)

  # Somebody waits for the answer right now.
  defp waited_for do
    expr(
      fragment("coalesce(? ->> 'extension' = ?, false)", decision, ^Coding.plugin()) or
        fragment("coalesce(? ->> 'caller' = 'true', false)", decision)
    )
  end
end
