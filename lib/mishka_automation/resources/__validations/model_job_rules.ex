# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.ModelJobRules do
  @moduledoc """
  What a `MishkaAutomation.ModelJob` must hold, each refusal one sentence under its field:

    * its `job` is a job kind that is installed (`MishkaAutomation.Plugins`, `:model_jobs`);
    * its model and its fallback are models of the row's site, on, and passed their conformance
      test: a model that is off or untested cannot take a job, nor one that failed the suite
      Safety (`MishkaAutomation.Evals.Safety`);
    * a job never falls back to its own model;
    * a job that differs from another (`MishkaAutomation.ModelJob.apart/1`: the judge from the
      writer) shares no model with it by any path: not its model, not its fallback, and the two
      never fall back to one model, since then one model would grade its own work, which passes
      too much.

  Two reads at most: the two models by id, and the rows of the jobs it must differ from that use
  one of them. A save of many jobs at once (`MishkaAutomation.Settings.Providers.save_jobs/3`)
  puts the jobs it is setting in the changeset's context
  (`planned_jobs: %{job => {model_id, fallback_id}}`), which are read instead of the rows of those
  jobs, so swapping two jobs' models is one save.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.{Model, ModelJob, Plugins}

  @impl true
  def validate(changeset, _opts, _context) do
    site_id = changeset.to_tenant || Ash.Changeset.get_attribute(changeset, :site_id)
    job = Ash.Changeset.get_attribute(changeset, :job)
    model_id = Ash.Changeset.get_attribute(changeset, :model_id)
    fallback_id = Ash.Changeset.get_attribute(changeset, :fallback_id)

    with {:ok, _kind} <- kind(job),
         {:ok, models} <- models(site_id, [model_id, fallback_id]),
         :ok <- usable(models, model_id, :model_id),
         :ok <- usable(models, fallback_id, :fallback_id),
         :ok <- not_itself(model_id, fallback_id) do
      apart(site_id, job, {model_id, fallback_id}, changeset.context[:planned_jobs] || %{})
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
    |> Ash.Query.select([:id, :name, :off_at, :conformance_at, :safety, :safety_why])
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

      model ->
        case Safety.failed(model) do
          nil -> :ok
          sentence -> {:error, field: field, message: sentence}
        end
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

  defp apart(site_id, job, mine, planned) do
    {typed, saved} = job |> ModelJob.apart() |> Enum.split_with(&Map.has_key?(planned, &1))

    with {:ok, rows} <- saved_rows(site_id, saved, mine) do
      typed
      |> Enum.map(&{&1, planned[&1]})
      |> Kernel.++(rows)
      |> Enum.find_value(:ok, &clash(mine, &1))
    end
  end

  # The saved rows of `jobs` that use one of `mine`'s models, as their model or their fallback.
  defp saved_rows(_site_id, [], _mine), do: {:ok, []}

  defp saved_rows(site_id, jobs, {model_id, fallback_id}) do
    ids = Enum.filter([model_id, fallback_id], &is_binary/1)

    ModelJob
    |> Ash.Query.filter(job in ^jobs and (model_id in ^ids or fallback_id in ^ids))
    |> Ash.Query.select([:id, :job, :model_id, :fallback_id])
    |> Ash.read(authorize?: false, tenant: site_id, page: false)
    |> case do
      {:ok, rows} -> {:ok, Enum.map(rows, &{&1.job, {&1.model_id, &1.fallback_id}})}
      {:error, _error} -> {:error, field: :model_id, message: pick_one()}
    end
  end

  defp clash({model, _fallback}, {other, {model, _its_fallback}}),
    do:
      refused(
        :model_id,
        gettext(
          ~s(This job must use another model than "{$other}". A model that grades its own work passes too much.),
          other: label(other)
        )
      )

  defp clash({model, _fallback}, {other, {_its_model, model}}),
    do:
      refused(
        :model_id,
        gettext(
          ~s("{$other}" falls back to this model, so this job must use another one. A model that grades its own work passes too much.),
          other: label(other)
        )
      )

  defp clash({_model, fallback}, {other, {fallback, _its_fallback}}) when is_binary(fallback),
    do:
      refused(
        :fallback_id,
        gettext(
          ~s(This job must fall back to another model than the one "{$other}" uses. A model that grades its own work passes too much.),
          other: label(other)
        )
      )

  defp clash({_model, fallback}, {other, {_its_model, fallback}}) when is_binary(fallback),
    do:
      refused(
        :fallback_id,
        gettext(
          ~s("{$other}" falls back to this model too, so this job must fall back to another one, or "stop". A model that grades its own work passes too much.),
          other: label(other)
        )
      )

  defp clash(_mine, _other), do: nil

  defp refused(field, message), do: {:error, field: field, message: message}

  defp label(job) do
    case Plugins.fetch(:model_jobs, job) do
      {:ok, module} -> module.info().label
      :error -> job
    end
  end
end
