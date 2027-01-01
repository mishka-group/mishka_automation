# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.FindingRows do
  @moduledoc """
  The findings the table of Checks and learning shows, those asked in `check` and `pack`
  (`MishkaAutomation.Evals.Packs.entry/2`), and of `workflow_id` and `run_id` (the run it was met in first or last) when given, and those that hold the words `q` in what the
  check said, its name, its place or what it is about; each with its run's number, its workflow, its site and who marked it. `seen` says which:

    * none: those that stand (`stands`), new ones first, then the one met last;
    * `:new`, `:known`: of those;
    * `:fixed`: those whose work has them no more, the one met last first;
    * `:ended`: those that stand no more for another reason, the one met last first;
    * `:any`: every one that is kept, the one met last first.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.Evals.Packs

  @impl true
  def prepare(query, _opts, _context) do
    query
    |> seen(Ash.Query.get_argument(query, :seen))
    |> kept(:check)
    |> kept(:pack)
    |> kept(:workflow_id)
    |> kept(:run_id)
    |> kept(:q)
    |> Ash.Query.load([
      :keeps,
      :stands,
      :repair,
      :lesson_id,
      :lesson,
      last_run: [:number, :state],
      workflow: [:name, :owner_id],
      known_by: [:name, :email],
      site: [:name]
    ])
  end

  defp seen(query, :any), do: Ash.Query.sort(query, last_at: :desc, id: :desc)

  defp seen(query, :fixed),
    do: query |> Ash.Query.filter(state == :over and over_why == :fixed) |> seen(:any)

  defp seen(query, :ended), do: query |> Ash.Query.filter(ended) |> seen(:any)

  defp seen(query, nil),
    do:
      query
      |> Ash.Query.filter(stands)
      |> Ash.Query.sort(seen: :desc, last_at: :desc, id: :desc)

  defp seen(query, seen), do: query |> Ash.Query.filter(seen == ^seen) |> seen(nil)

  defp kept(query, name) do
    case Ash.Query.get_argument(query, name) do
      nil -> query
      value when name == :workflow_id -> Ash.Query.filter(query, workflow_id == ^value)
      value when name == :run_id -> of_run(query, value)
      value when name == :q -> said(query, value)
      value when name in [:check, :pack] -> Ash.Query.filter(query, ^Packs.asked_for(value))
    end
  end

  defp of_run(query, id), do: Ash.Query.filter(query, last_run_id == ^id or run_id == ^id)

  defp said(query, q) do
    like = "%" <> String.replace(q, ["\\", "%", "_"], &("\\" <> &1)) <> "%"

    Ash.Query.filter(
      query,
      ilike(said, ^like) or ilike(check_name, ^like) or ilike(place, ^like) or
        ilike(about, ^like) or ilike(step_name, ^like)
    )
  end
end
