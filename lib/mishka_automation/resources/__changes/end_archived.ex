# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.EndArchived do
  @moduledoc """
  The runs of an archived workflow end (`MishkaAutomation.Workflow.Archived`). `do: :queue`, on the
  archive itself, queues the job for after the grace; `do: :end`, the job, stops them.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Workflow.Archived

  @impl true
  def change(changeset, opts, _context), do: changeset |> ends(opts[:do])

  defp ends(changeset, :queue) do
    Ash.Changeset.after_action(changeset, fn _changeset, workflow ->
      :ok = Archived.queue(workflow, Archived.grace())
      {:ok, workflow}
    end)
  end

  defp ends(changeset, :end) do
    Ash.Changeset.before_action(changeset, fn %{data: workflow} = changeset ->
      :ok = Archived.end_runs(workflow)
      changeset
    end)
  end
end
