# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.ModelUnused do
  @moduledoc """
  Refuses to remove a `MishkaAutomation.Model`, or a `MishkaAutomation.ModelProvider` with its models,
  that its site works with, naming what does: the jobs that use a model of it or fall back to it
  (removing it would take the job's row with it), and the workflows whose AI steps name one in their
  draft or their live version (`MishkaAutomation.Workflow`'s `:holding_model`). Two reads of its site,
  one more for a provider's models, without authorization: what a person may not see still uses it.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Model, ModelJob, ModelProvider, Plugins, Workflow}

  @named 3

  @impl true
  def validate(%{data: %{site_id: site_id} = record}, _opts, _context) do
    with {:ok, [_one | _more] = ids} <- models(record),
         {:ok, jobs} <- jobs(ids, site_id),
         {:ok, workflows} <- workflows(ids, site_id) do
      unused(said_of_jobs(jobs, ids, record) ++ said_of_steps(workflows, record))
    else
      {:ok, []} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  defp models(%Model{id: id}), do: {:ok, [id]}

  defp models(%ModelProvider{id: id, site_id: site_id}) do
    Model
    |> Ash.Query.filter(provider_id == ^id)
    |> Ash.Query.select([:id])
    |> Ash.read(authorize?: false, tenant: site_id, page: false)
    |> case do
      {:ok, models} -> {:ok, Enum.map(models, & &1.id)}
      {:error, error} -> {:error, error}
    end
  end

  defp jobs(ids, site_id) do
    ModelJob
    |> Ash.Query.filter(model_id in ^ids or fallback_id in ^ids)
    |> Ash.Query.select([:id, :job, :model_id])
    |> Ash.Query.sort(job: :asc)
    |> Ash.read(authorize?: false, tenant: site_id, page: false)
  end

  defp workflows(ids, site_id) do
    Workflow
    |> Ash.Query.for_read(:holding_model, %{models: ids}, tenant: site_id)
    |> Ash.Query.select([:id, :name])
    |> Ash.read(authorize?: false, page: [limit: @named, count: true])
  end

  defp unused([]), do: :ok
  defp unused(sentences), do: {:error, field: :id, message: Enum.join(sentences, " ")}

  defp said_of_jobs([], _ids, _record), do: []

  defp said_of_jobs(jobs, ids, record) do
    {users, backups} = Enum.split_with(jobs, &(&1.model_id in ids))

    Enum.filter(
      [
        users != [] && uses(record, named(users)),
        backups != [] && falls_back(record, named(backups)),
        gettext("Give it another model first.")
      ],
      &is_binary/1
    )
  end

  defp uses(%Model{}, jobs), do: gettext("The job {$jobs} uses this model.", jobs: jobs)

  defp uses(%ModelProvider{}, jobs),
    do: gettext("The job {$jobs} uses a model of this provider.", jobs: jobs)

  defp falls_back(%Model{}, jobs),
    do: gettext("The job {$jobs} falls back to this model.", jobs: jobs)

  defp falls_back(%ModelProvider{}, jobs),
    do: gettext("The job {$jobs} falls back to a model of this provider.", jobs: jobs)

  defp said_of_steps(%{results: []}, _record), do: []

  defp said_of_steps(%{results: workflows, count: count}, record),
    do: [named_by(record, count, Enum.map_join(workflows, ", ", &~s("#{&1.name}")))]

  defp named_by(%Model{}, count, names),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{A step of 1 workflow names this model: {$names}. Pick another model on that step first.}}\n* {{Steps of {$count} workflows name this model, {$names} among them. Pick another model on those steps first.}}",
        count: count,
        names: names
      )

  defp named_by(%ModelProvider{}, count, names),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{A step of 1 workflow names a model of this provider: {$names}. Pick another model on that step first.}}\n* {{Steps of {$count} workflows name a model of this provider, {$names} among them. Pick another model on those steps first.}}",
        count: count,
        names: names
      )

  defp named(jobs), do: Enum.map_join(jobs, ", ", &~s("#{label(&1.job)}"))

  defp label(job) do
    case Plugins.fetch(:model_jobs, job) do
      {:ok, module} -> module.info().label
      :error -> job
    end
  end
end
