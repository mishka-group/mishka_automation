# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.PublisherText do
  @moduledoc """
  Fills `published_by_text` of the versions a read across every site returns
  (`MishkaAutomation.Version`'s `:master_for_workflow` and `:master_get`), as
  `MishkaAutomation.People.by_id/2` names the people for the reader: a master's name included.
  It is one query for the whole page, with no site, and no other read of the versions.

  The calculation cannot be loaded in such a read: its own load reads the versions again with no
  site, which their primary read refuses.
  """

  use Ash.Resource.Preparation

  @impl true
  def prepare(query, _opts, context) do
    Ash.Query.after_action(query, fn _query, records -> {:ok, filled(records, context.actor)} end)
  end

  defp filled(records, actor) do
    names = MishkaAutomation.People.by_id(Enum.map(records, & &1.published_by_id), actor)

    Enum.map(records, fn record ->
      text = names |> Map.get(record.published_by_id) |> then(&(&1 && &1.name))
      Map.put(record, :published_by_text, text)
    end)
  end
end
