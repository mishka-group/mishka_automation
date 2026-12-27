# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.DeckPicks do
  @moduledoc """
  The picks of the Decisions page's deck (#124) on its reads (`:deck_waiting`, `:deck_answered`,
  `:deck_expired`), in the same query:

    * `site_id`: only that site's cards. It narrows, never widens: a site user already reads only
      their own site (`MishkaAutomation.Resources.Preparations.MayAnswer`), so another site's id
      reads nothing;
    * `workflow_id`: only the cards of that workflow, a run's (through its run) or a level card's
      (its own `workflow_id`);
    * `only_urgent`: only the cards marked Urgent.

  An argument left `nil` keeps every card.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  @impl true
  def prepare(query, _opts, _context) do
    query
    |> site(Ash.Query.get_argument(query, :site_id))
    |> workflow(Ash.Query.get_argument(query, :workflow_id))
    |> urgent(Ash.Query.get_argument(query, :only_urgent))
  end

  defp site(query, nil), do: query
  defp site(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp workflow(query, nil), do: query

  defp workflow(query, workflow_id) do
    Ash.Query.filter(
      query,
      workflow_id == ^workflow_id or exists(run, workflow_id == ^workflow_id)
    )
  end

  defp urgent(query, true), do: Ash.Query.filter(query, urgent == true)
  defp urgent(query, _every_card), do: query
end
