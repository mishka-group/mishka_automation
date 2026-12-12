# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.HistoryRows do
  @moduledoc """
  The read of the Trust page's History (`MishkaAutomation.LevelChange :history` and its master
  twin, `MishkaAutomation.Resources.Fragments.LevelChangeTable`): keeps the kind `of_kind` names
  (a kind the ledger does not keep yet reads nothing, so the filter is the same before and after
  the engine adds one) and one workflow's entries when `workflow_id` is given, and loads what a row
  draws: the workflow's name (its id and name only, through `:read_any`, so a master on All sites
  reads each entry's workflow on its own site) and who (`by_text`).
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.Workflow

  @impl true
  def prepare(query, _opts, _context) do
    query
    |> of_kind(Ash.Query.get_argument(query, :of_kind))
    |> of_workflow(Ash.Query.get_argument(query, :workflow_id))
    |> Ash.Query.load(workflow: workflow(), by_text: [])
  end

  defp of_kind(query, nil), do: query

  defp of_kind(query, word) do
    case Enum.find(kinds(query.resource), &(Atom.to_string(&1) == word)) do
      nil -> Ash.Query.filter(query, false)
      kind -> Ash.Query.filter(query, kind == ^kind)
    end
  end

  defp kinds(resource) do
    resource
    |> Ash.Resource.Info.attribute(:kind)
    |> Map.get(:constraints, [])
    |> Keyword.get(:one_of, [])
  end

  defp of_workflow(query, nil), do: query
  defp of_workflow(query, id), do: Ash.Query.filter(query, workflow_id == ^id)

  defp workflow do
    Workflow
    |> Ash.Query.for_read(:read_any)
    |> Ash.Query.select([:id, :site_id, :name])
  end
end
