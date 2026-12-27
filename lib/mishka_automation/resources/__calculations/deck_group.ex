# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.DeckGroup do
  @moduledoc """
  Which group of the waiting deck a card stands in for the person `person_id` of `person_site_id` (nil
  for a master), the first that fits, the last two before the others:

  | Group | The card |
  |---|---|
  | 1 | was given to the person |
  | 2 | is one that somebody waits for right now: a call through the MCP hub, a coding agent that asks, or a caller the run has not answered yet (`"caller"` on the card, `MishkaAutomation.Decisions.Card`) |
  | 3 | ends by itself at a time; the one that ends soonest stands first |
  | 4 | has no end, such as a note that asks to be shared |
  | 5 | is one the person can only end, whichever of the others it would be: a call about somebody else's own note, or a note that is gone (`ends_only/1` and `note_gone/0` of `MishkaAutomation.Decisions.Audience`) |
  | 6 | is one the person can only read, such as a call that acts as a master, for a site's admin, or a question they asked themselves (`reads_only/1` and `barred/1`) |

  With `ends?: true` it is when the card ends instead (`deck_end`), for one of group 3, nil for any other:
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
        ^only_reads(person) -> 6
        ^only_ends(person) -> 5
        ^given(id) -> 1
        purpose == :hub or ^waited_for() -> 2
        not is_nil(until) -> 3
        true -> 4
      end
    )
  end

  defp only_reads(person),
    do: expr(^Audience.reads_only(person) or ^Audience.barred(person))

  defp only_ends(person),
    do: expr(^Audience.ends_only(person) or ^Audience.note_gone())

  defp ends(person, id) do
    expr(
      if not (purpose == :hub or ^waited_for() or ^given(id) or ^Audience.barred(person) or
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
