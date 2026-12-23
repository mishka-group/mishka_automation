# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Later do
  @moduledoc "The minute after an archive (`MishkaAutomation.Workflow.Archived`), without waiting for it."

  import ExUnit.Assertions

  alias MishkaAutomation.Engine.Workers.EndArchived
  alias MishkaAutomation.Repo

  @doc "Runs the job the archive of `workflow` queued, as a minute after the archive."
  @spec minute_later(map()) :: term()
  def minute_later(%{id: id}) do
    Repo.query!(
      "UPDATE mishka_automation_workflows SET archived_at = archived_at - interval '1 minute' WHERE id = $1",
      [Ecto.UUID.dump!(id)]
    )

    assert [job] = queued(id)
    Repo.delete!(job)
    answer = EndArchived.perform(job)
    MishkaAutomation.Test.Engine.drain()
    answer
  end

  @doc "The jobs that wait to end the runs of the workflow `id`."
  @spec queued(String.t()) :: [Oban.Job.t()]
  def queued(id) do
    Oban.Job
    |> Repo.all()
    |> Enum.filter(&(&1.worker =~ "EndArchived" and &1.args["primary_key"] == %{"id" => id}))
  end
end
