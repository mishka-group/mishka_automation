# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.ModelUnused do
  @moduledoc """
  Refuses to remove a `MishkaAutomation.Model` that a job of its site uses or falls back to,
  naming the jobs: removing it would take the job's row with it. One read of the site's
  `MishkaAutomation.ModelJob` rows that name the model, without authorization: a job the person
  may not see still uses it.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{ModelJob, Plugins}

  @impl true
  def validate(%{data: %{id: id, site_id: site_id}}, _opts, _context) do
    ModelJob
    |> Ash.Query.filter(model_id == ^id or fallback_id == ^id)
    |> Ash.Query.select([:id, :job, :model_id])
    |> Ash.Query.sort(job: :asc)
    |> Ash.read(authorize?: false, tenant: site_id, page: false)
    |> unused(id)
  end

  defp unused({:ok, []}, _id), do: :ok

  defp unused({:ok, jobs}, id) do
    {users, backups} = Enum.split_with(jobs, &(&1.model_id == id))

    message =
      [
        users != [] && gettext("The job {$jobs} uses this model.", jobs: named(users)),
        backups != [] &&
          gettext("The job {$jobs} falls back to this model.", jobs: named(backups)),
        gettext("Give it another model first.")
      ]
      |> Enum.filter(&is_binary/1)
      |> Enum.join(" ")

    {:error, field: :id, message: message}
  end

  defp unused({:error, error}, _id), do: {:error, error}

  defp named(jobs), do: Enum.map_join(jobs, ", ", &~s("#{label(&1.job)}"))

  defp label(job) do
    case Plugins.fetch(:model_jobs, job) do
      {:ok, module} -> module.info().label
      :error -> job
    end
  end
end
