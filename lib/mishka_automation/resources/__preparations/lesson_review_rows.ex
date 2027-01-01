# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.LessonReviewRows do
  @moduledoc """
  What `MishkaAutomation.LessonReview`'s `:rows` and its master twin are kept to, by the arguments that are given, the
  newest first, each with its workflow, its run and its site.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  @impl true
  def prepare(query, _opts, _context) do
    [:run_id, :step_id, :task_id, :note_id, :workflow_id, :state, :q]
    |> Enum.reduce(query, fn name, query ->
      kept(query, name, Ash.Query.get_argument(query, name))
    end)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.load(workflow: [:name], run: [:number], site: [:name])
  end

  defp kept(query, _name, nil), do: query
  defp kept(query, :run_id, id), do: Ash.Query.filter(query, run_id == ^id)
  defp kept(query, :step_id, id), do: Ash.Query.filter(query, step_id == ^id)
  defp kept(query, :task_id, id), do: Ash.Query.filter(query, task_id == ^id)
  defp kept(query, :note_id, id), do: Ash.Query.filter(query, note_id == ^id)
  defp kept(query, :workflow_id, id), do: Ash.Query.filter(query, workflow_id == ^id)
  defp kept(query, :state, state), do: Ash.Query.filter(query, state == ^state)

  defp kept(query, :q, q) do
    like = "%" <> String.replace(q, ["\\", "%", "_"], &("\\" <> &1)) <> "%"
    Ash.Query.filter(query, ilike(check_name, ^like) or ilike(workflow.name, ^like))
  end
end
