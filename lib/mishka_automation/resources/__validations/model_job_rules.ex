# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.ModelJobRules do
  @moduledoc """
  What a `MishkaAutomation.ModelJob` must hold, each refusal one sentence under its field:

    * its `job` is a job kind that is installed (`MishkaAutomation.Plugins`, `:model_jobs`);
    * its model and its fallback are models of the row's site, on, and passed their conformance
      test: a model that is off or untested cannot take a job;
    * a job never falls back to its own model;
    * a job that differs from another (`differs_from` of its kind: the judge from the writer) never
      uses that job's model, and the other job never takes this one's: a model that grades its own
      work passes too much.

  Two reads at most: the two models by id, and the rows of the jobs it must differ from. A save
  of many jobs at once (`MishkaAutomation.Settings.Providers.save_jobs/3`) puts the models it is
  setting in the changeset's context (`planned_jobs: %{job => model_id}`), which are read instead
  of the rows of those jobs, so swapping two jobs' models is one save.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Model, ModelJob, Plugins}

  @impl true
  def validate(changeset, _opts, _context) do
    site_id = changeset.to_tenant || Ash.Changeset.get_attribute(changeset, :site_id)
    job = Ash.Changeset.get_attribute(changeset, :job)
    model_id = Ash.Changeset.get_attribute(changeset, :model_id)
    fallback_id = Ash.Changeset.get_attribute(changeset, :fallback_id)

    with {:ok, kind} <- kind(job),
         {:ok, models} <- models(site_id, [model_id, fallback_id]),
         :ok <- usable(models, model_id, :model_id),
         :ok <- usable(models, fallback_id, :fallback_id),
         :ok <- not_itself(model_id, fallback_id) do
      differs(site_id, job, kind, model_id, changeset.context[:planned_jobs] || %{})
    end
  end

  defp kind(job) do
    case Plugins.fetch(:model_jobs, job) do
      {:ok, module} -> {:ok, module}
      :error -> {:error, field: :job, message: gettext("Choose a job that is installed.")}
    end
  end

  defp models(site_id, ids) when is_binary(site_id) do
    ids = Enum.filter(ids, &is_binary/1)

    Model
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :name, :off_at, :conformance_at])
    |> Ash.read(authorize?: false, tenant: site_id, page: false)
    |> case do
      {:ok, models} -> {:ok, Map.new(models, &{&1.id, &1})}
      {:error, _error} -> {:error, field: :model_id, message: pick_one()}
    end
  end

  defp models(_site_id, _ids), do: {:error, field: :model_id, message: pick_one()}

  defp usable(_models, nil, :fallback_id), do: :ok

  defp usable(models, id, field) do
    case models[id] do
      nil ->
        {:error, field: field, message: pick_one()}

      %{off_at: %DateTime{}, name: name} ->
        {:error,
         field: field,
         message: gettext("{$model} is turned off, so it cannot take a job.", model: name)}

      %{conformance_at: nil, name: name} ->
        {:error,
         field: field,
         message:
           gettext("{$model} has not passed its conformance test, so it cannot take a job.",
             model: name
           )}

      _usable ->
        :ok
    end
  end

  defp pick_one, do: gettext("Pick a model of this site.")

  defp not_itself(id, id),
    do:
      {:error,
       field: :fallback_id,
       message:
         gettext(~s(A job never falls back to the model it uses. Pick another model, or "stop".))}

  defp not_itself(_model_id, _fallback_id), do: :ok

  defp differs(site_id, job, kind, model_id, planned) do
    others =
      [Plugins.values(kind).differs_from | differing_from(job)]
      |> Enum.filter(&is_binary/1)
      |> Enum.uniq()

    {typed, saved} = Enum.split_with(others, &Map.has_key?(planned, &1))

    case Enum.find(typed, &(planned[&1] == model_id)) do
      nil when saved == [] -> :ok
      nil -> same_model(site_id, saved, model_id)
      other -> same_refused(other)
    end
  end

  # The jobs whose kind says they must differ from `job`.
  defp differing_from(job) do
    for module <- Plugins.all(:model_jobs),
        Plugins.values(module).differs_from == job,
        do: Plugins.key(module)
  end

  defp same_model(site_id, others, model_id) do
    ModelJob
    |> Ash.Query.filter(job in ^others and model_id == ^model_id)
    |> Ash.Query.select([:id, :job])
    |> Ash.read(authorize?: false, tenant: site_id, page: false)
    |> case do
      {:ok, []} ->
        :ok

      {:ok, [%{job: other} | _rest]} ->
        same_refused(other)

      {:error, _error} ->
        {:error, field: :model_id, message: pick_one()}
    end
  end

  defp same_refused(other),
    do:
      {:error,
       field: :model_id,
       message:
         gettext(
           ~s(This job must use another model than "{$other}". A model that grades its own work passes too much.),
           other: label(other)
         )}

  defp label(job) do
    case Plugins.fetch(:model_jobs, job) do
      {:ok, module} -> module.info().label
      :error -> job
    end
  end
end
