# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.DeckOrder do
  @moduledoc """
  The one order of the waiting deck (`MishkaAutomation.Wait`'s `:deck_waiting`), in the same query:
  by the group of each card for the person who reads
  (`MishkaAutomation.Resources.Calculations.DeckGroup`), and in each group as the cards came, the
  oldest first. Every page that lists a person's cards reads them through it.
  """

  use Ash.Resource.Preparation

  @as_they_came [inserted_at: :asc, id: :asc]

  @impl true
  def prepare(query, _opts, %{actor: %{id: id}}) when is_binary(id),
    do: Ash.Query.sort(query, [{:deck_group, {%{person_id: id}, :asc}} | @as_they_came])

  def prepare(query, _opts, _context), do: Ash.Query.sort(query, @as_they_came)
end
