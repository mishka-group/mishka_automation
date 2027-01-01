# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.KnowledgeNoteFinds do
  @moduledoc """
  How often search found each note on each of the last 14 days, the oldest first and today last, on its site's clock
  (`MishkaAutomation.KnowledgeNoteDay`): the small chart of a note card on Knowledge and the
  "Found" number of the Note page. A day nothing found it is 0. One query for every note of the
  read, also when they are of several sites, read as the system: the notes themselves were read as the
  person.

      calculate :finds, {:array, :integer}, MishkaAutomation.Resources.Calculations.KnowledgeNoteFinds
  """

  use Ash.Resource.Calculation

  require Ash.Query

  alias MishkaAutomation.SiteClock

  @days 14

  @doc "How many days the chart holds."
  @spec days() :: pos_integer()
  def days, do: @days

  @impl true
  def load(_query, _opts, _context), do: [:site_id]

  @impl true
  def calculate([], _opts, _context), do: []

  def calculate(records, _opts, context) do
    ids = Enum.map(records, & &1.id)

    firsts =
      records
      |> Enum.map(&(context.tenant || &1.site_id))
      |> Enum.uniq()
      |> Map.new(&{&1, first(&1)})

    earliest = firsts |> Map.values() |> Enum.min(Date)

    finds =
      MishkaAutomation.KnowledgeNoteDay
      |> Ash.Query.for_read(:engine_read, %{}, tenant: context.tenant, authorize?: false)
      |> Ash.Query.filter(note_id in ^ids and day >= ^earliest)
      |> Ash.Query.select([:note_id, :day, :finds])
      |> Ash.read!(page: false)
      |> Map.new(&{{&1.note_id, &1.day}, &1.finds})

    Enum.map(records, fn note ->
      first = Map.fetch!(firsts, context.tenant || note.site_id)
      Enum.map(0..(@days - 1), &Map.get(finds, {note.id, Date.add(first, &1)}, 0))
    end)
  end

  defp first(site_id), do: site_id |> SiteClock.today() |> Date.add(1 - @days)
end
