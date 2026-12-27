# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder.Offers do
  @moduledoc """
  What a site offers the Prompt chip of an AI step (`MishkaAutomation.AI.Builder.PromptSetup`): its
  jobs with the model, effort and fallback Settings gives each, the models a job may take, the
  shapes extensions offer, and whether a machine starts coding agents (`agents`). Read once when the
  chip opens (`read/1`), with the reads the Settings page makes
  (`MishkaAutomation.Settings.Providers`).

  A choice is one text, `"job:<key>"` or `"model:<row id>"`, so a job and a model sit in one list.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Provider
  alias MishkaAutomation.AI.StepType.Extract
  alias MishkaAutomation.Coding.Dispatch.Ready
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Settings.Providers

  @typedoc """
  What `read/1` answers; `jobs` as `MishkaAutomation.Settings.Providers.jobs/2`, with `cheaper?`.
  `usual` is what the step's last runs cost (`MishkaAutomation.Spend.Page.usual/4`), which the
  Prompt chip adds.
  """
  @type t :: %{
          required(:jobs) => [map()],
          required(:models) => [{String.t(), String.t()}],
          optional(:labels) => %{optional(String.t()) => String.t()},
          required(:shapes) => [{String.t(), String.t()}],
          required(:unpriced) => [String.t()],
          optional(:pictures) => [String.t()],
          required(:agents) => %{
            runner: :ok | {:error, String.t()},
            server: :ok | {:error, String.t()}
          },
          optional(:usual) => map() | nil
        }

  @doc "What `site_id` offers; nothing to pick without a site."
  @spec read(String.t() | nil) :: t()
  def read(site_id) do
    providers = Providers.list(site_id)

    %{
      jobs: site_id |> Providers.jobs(providers) |> Enum.map(&cheaper/1),
      models: Providers.job_models(providers),
      labels: Providers.labels(providers),
      shapes: Enum.map(Extract.shapes(), &{inspect(&1), inspect(&1)}),
      unpriced: unpriced(providers),
      pictures: pictures(providers),
      agents: Ready.kinds(site_id)
    }
  end

  # The models (their row ids) no price is known for.
  defp unpriced(providers) do
    for provider <- providers,
        model <- provider.models,
        not Providers.priced?(provider, model),
        do: model.key
  end

  # The models (their row ids) that read pictures.
  defp pictures(providers) do
    for %{row: %{} = row, models: models} <- providers,
        model <- models,
        Provider.reads_pictures?(row, model.row),
        do: model.key
  end

  defp cheaper(job) do
    case Plugins.fetch(:model_jobs, job.id) do
      {:ok, module} -> Map.put(job, :cheaper?, Plugins.values(module).cheaper_at_warning)
      :error -> Map.put(job, :cheaper?, false)
    end
  end

  @doc """
  The choices of `offers` as `{label, value}`, the jobs first, each with its model, which says when it
  did not pass Safety, as does a job whose second model did not. One of `named` that takes no work now is
  kept at the end and says why. For a step that looks at a picture (`picture?`) only the ones whose
  model reads pictures are offered.
  """
  @spec choices(t() | nil, [String.t()], boolean()) :: [{String.t(), String.t()}]
  def choices(offers, named, picture? \\ false) do
    jobs = for job <- jobs(offers), do: {job_label(job), "job:" <> job.id}
    models = for {label, id} <- (offers || %{})[:models] || [], do: {label, "model:" <> id}
    {offered, blind} = Enum.split_with(jobs ++ models, &(not picture? or sees?(offers, &1)))
    known = MapSet.new(offered ++ blind, &elem(&1, 1))

    offered ++
      for({label, value} <- blind, value in named, do: {blind(label), value}) ++
      for(value <- named, not MapSet.member?(known, value), do: {gone(value, offers), value})
  end

  defp sees?(offers, {_label, "job:" <> key}),
    do: (job(offers, key) || %{})[:model] in seeing(offers)

  defp sees?(offers, {_label, "model:" <> id}), do: id in seeing(offers)

  defp seeing(offers), do: (offers || %{})[:pictures] || []

  defp blind(label), do: gettext("{$model} (reads no pictures)", model: label)

  defp job_label(%{name: name, model_name: model} = job) when is_binary(model) do
    shown = job[:labels][job[:model]] || model

    case second_unsafe?(job) do
      true ->
        gettext("{$job} · {$model} (its second model did not pass Safety)",
          job: name,
          model: shown
        )

      false ->
        "#{name} · #{shown}"
    end
  end

  defp job_label(%{name: name}), do: gettext("{$job} · no model yet", job: name)

  defp second_unsafe?(%{model: model, fallback: second, unsafe: unsafe}),
    do: is_map_key(unsafe, second) and not is_map_key(unsafe, model)

  defp second_unsafe?(_job), do: false

  defp gone("job:" <> job, _offers),
    do: gettext("{$job} (this site has no such job)", job: job)

  defp gone("model:" <> id, %{labels: labels}) when is_map_key(labels, id), do: labels[id]
  defp gone(_model, _offers), do: gettext("A model that is off or not tested, or is gone")

  @doc "Whether no price is known for the model the choice `named` (`of/1`) asks."
  @spec unpriced?(t() | nil, map() | nil) :: boolean()
  def unpriced?(%{unpriced: ids}, %{"model_id" => id}), do: id in ids

  def unpriced?(%{unpriced: ids} = offers, %{"job" => key}) do
    case job(offers, key) do
      %{model: model} when is_binary(model) -> model in ids
      _none -> false
    end
  end

  def unpriced?(_offers, _named), do: false

  @doc "The job named `key` in `offers`, or nil."
  @spec job(t() | nil, String.t() | nil) :: map() | nil
  def job(offers, key), do: offers |> jobs() |> Enum.find(&(&1.id == key))

  defp jobs(offers), do: (offers || %{})[:jobs] || []

  @doc "The choice a step's or a candidate's settings (text keys) name; the Default job when none."
  @spec named(map()) :: String.t()
  def named(%{"model_id" => id}) when is_binary(id) and id != "", do: "model:" <> id
  def named(%{"job" => job}) when is_binary(job) and job != "", do: "job:" <> job
  def named(_settings), do: "job:default"

  @doc ~S(The settings a choice writes: `%{"job" => key}` or `%{"model_id" => id}`; nil for no choice.)
  @spec of(term()) :: map() | nil
  def of("job:" <> job) when job != "", do: %{"job" => job}
  def of("model:" <> id) when id != "", do: %{"model_id" => id}
  def of(_none), do: nil
end
