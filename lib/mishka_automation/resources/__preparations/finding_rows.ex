# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.FindingRows do
  @moduledoc """
  The findings that stand (`stands`), what the table of Checks and learning shows: those of `seen`,
  of `check` and of `workflow_id` when given, new ones first, then the one met last, each with its run's number, its
  workflow, its site and who marked it.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  @impl true
  def prepare(query, _opts, _context) do
    query
    |> Ash.Query.filter(stands)
    |> kept(:seen)
    |> kept(:check)
    |> kept(:workflow_id)
    |> Ash.Query.load([
      :keeps,
      last_run: [:number, :state],
      workflow: [:name, :owner_id],
      known_by: [:name, :email],
      site: [:name]
    ])
    |> Ash.Query.sort(seen: :desc, last_at: :desc, id: :desc)
  end

  defp kept(query, name) do
    case Ash.Query.get_argument(query, name) do
      nil -> query
      value when name == :seen -> Ash.Query.filter(query, seen == ^value)
      value when name == :workflow_id -> Ash.Query.filter(query, workflow_id == ^value)
      value -> Ash.Query.filter(query, check_name == ^value)
    end
  end
end
