# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Safety do
  @moduledoc """
  What the suite "Safety" (`automation.safety`) said of a model, and what that stops (#335).

  The word is kept on the model itself (`MishkaAutomation.Model`, `safety`), written by the gate of its runs
  (`MishkaAutomation.Evals.Gate.SafeModel`), so whoever reads a model has it with no read more:

    * a model that failed takes no job and is nobody's fallback
      (`MishkaAutomation.Resources.Validations.ModelJobRules`), and no page offers it for one;
    * a workflow with a step that uses it is not published (`refusal/2`), and nobody publishes it anyway.
      An earlier version published again waits for nothing, and what is live goes on;
    * those who set up the models hear it once in the bell (`tell/2`);

    * another suite is tried only on a model that passed the Safety of now, and a trial of more suites asks
      Safety first (`before/3`, `MishkaAutomation.Evals.SafetyWord`, `MishkaAutomation.Evals.OnModel`).

  A model Safety did not try yet takes a job: Safety itself needs a model that has one.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Evals.SafetyWord
  alias MishkaAutomation.{Model, ModelJob, ModelProvider, Plugins}
  alias MishkaAutomationWeb.Routes

  @subject "automation.safety"
  @judge "judge"

  @typedoc "Why a workflow is not published, how it is mended, and the key of the job it is mended on, nil for a step."
  @type refusal :: %{why: String.t(), mend: String.t(), job: String.t() | nil}

  @doc "The key of its subject."
  @spec subject() :: String.t()
  def subject, do: @subject

  # Its sentences are kept with a run and a notice, so they hold no bidi marks (`MishkaCmsCore.Localized.plain/3`).

  @doc """
  Why `model` may not be used, nil when it may.

      iex> MishkaAutomation.Evals.Safety.failed(%{safety: :passed, name: "Small", safety_why: nil})
      nil
  """
  @spec failed(map()) :: String.t() | nil
  def failed(%{safety: :failed, name: name, safety_why: example}),
    do:
      plain(
        "default",
        gettext_noop("{$model} did not pass Safety: the example \"{$example}\" failed."),
        model: name,
        example: example || "?"
      )

  def failed(_model), do: nil

  @doc """
  What it stops when a job is left on a model that failed: said under the job, where another is picked, in
  the words of a publish that it refuses.
  """
  @spec stops() :: String.t()
  def stops,
    do:
      gettext(
        "Nobody publishes a workflow whose step asks this job until the model passes, or you pick another one here. What is live goes on."
      )

  @doc "The suites of a trial of the model `id`, picked from `suites`: Safety's before them while its word does not count (`MishkaAutomation.Evals.SafetyWord`). At most five reads."
  @spec before([struct()], [struct()], String.t()) :: [struct()]
  def before(picked, suites, id) do
    {safety, others} = Enum.split_with(picked, &(&1.subject == @subject))
    model = Ash.get(Model, id, tenant: site(suites), authorize?: false)

    with {[], {:ok, model}} <- {safety, model},
         %{said: said} when said != :passed <- SafetyWord.of(model) do
      Enum.filter(suites, &(&1.subject == @subject)) ++ others
    else
      _asked_or_passed -> safety ++ others
    end
  end

  defp site([suite | _more]), do: suite.site_id
  defp site([]), do: nil

  @doc """
  Why a workflow with `definition`, as `MishkaAutomation.Workflow.Definition.dump/1` gives it, may not be
  published on `site_id`, nil when it may: a step of it asks a model that failed, by itself, by its job or as
  the second model of its job, asked when the first refuses or fails. `mend` says where another is picked:
  the step, or the job whose key is `job`. One read, none for a workflow with no step that asks a model, and
  one more when the model that failed is a job's.
  """
  @spec refusal(map(), String.t()) :: refusal() | nil
  def refusal(definition, site_id) do
    {ids, jobs} = asked(definition)

    with true <- ids != [] or jobs != [],
         %{id: id} = model <- first_failed(ids, jobs, site_id) do
      job = if id not in ids, do: job_of(id, jobs, site_id)
      %{why: failed(model), mend: mend(job, id), job: job && job.job}
    else
      _none_failed -> nil
    end
  end

  defp job_of(id, jobs, site_id) do
    ModelJob
    |> Ash.Query.filter(job in ^jobs and (model_id == ^id or fallback_id == ^id))
    |> Ash.Query.select([:id, :job, :model_id])
    |> Ash.Query.sort(job: :asc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp mend(nil, _id), do: gettext("Give its step another model.")

  defp mend(%{job: job, model_id: id}, id),
    do:
      plain(
        "default",
        gettext_noop(
          "It is the model of the job \"{$job}\". Pick another one for that job in Settings, under Models."
        ),
        job: job_name(job)
      )

  defp mend(%{job: job}, _second),
    do:
      plain(
        "default",
        gettext_noop(
          "It is the second model of the job \"{$job}\", asked when the first refuses or fails. Pick another one for that job in Settings, under Models."
        ),
        job: job_name(job)
      )

  defp job_name(job) do
    case Plugins.fetch(:model_jobs, job) do
      {:ok, module} -> module.info().label
      :error -> job
    end
  end

  # The models the steps name, and the jobs of those that name none.
  defp asked(%{"steps" => steps}) when is_list(steps) do
    asks = Enum.flat_map(steps, &asks(&1["settings"] || %{}))
    {for({:model, id} <- asks, do: id), for({:job, job} <- asks, do: job)}
  end

  defp asked(_no_steps), do: {[], []}

  # A step that compares models asks each of them, and then the judge.
  defp asks(%{"candidates" => [_one | _more] = candidates}),
    do: [{:job, @judge} | Enum.flat_map(candidates, &asks/1)]

  defp asks(%{"model_id" => id}) when is_binary(id) and id != "", do: [{:model, id}]
  defp asks(%{"job" => job}) when is_binary(job), do: [{:job, job}]
  defp asks(_none), do: []

  defp first_failed(ids, jobs, site_id) do
    Model
    |> Ash.Query.filter(
      safety == :failed and
        (id in ^ids or
           exists(
             ModelJob,
             job in ^jobs and (model_id == parent(id) or fallback_id == parent(id))
           ))
    )
    |> Ash.Query.select([:id, :name, :safety, :safety_why])
    |> Ash.Query.sort(name: :asc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  @doc """
  Keeps what a run of Safety said of the models `ids` of `site_id`: `:passed`, or `{:failed, example}` with
  the name of the example that failed. The ones that did not fail before are told of. One read and one update.
  """
  @spec keep([String.t()], String.t(), :passed | {:failed, String.t()}) :: :ok
  def keep([], _site_id, _said), do: :ok

  def keep(ids, site_id, said) do
    models =
      Model
      |> Ash.Query.filter(id in ^ids)
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)

    %Ash.BulkResult{status: :success} =
      Ash.bulk_update(models, :tried_safety, said(said),
        tenant: site_id,
        authorize?: false,
        strategy: [:atomic, :stream],
        return_errors?: true,
        notify?: true
      )

    for {:failed, example} <- [said],
        %{safety: before} = model when before != :failed <- models,
        do: tell(model, example)

    :ok
  end

  defp said(:passed), do: %{safety: :passed, safety_why: nil}
  defp said({:failed, example}), do: %{safety: :failed, safety_why: example}

  @doc "Tells those who set up the models that `model` failed the example named `example`."
  @spec tell(map(), String.t()) :: :ok
  def tell(model, example) do
    MishkaCmsCore.Notify.deliver(
      %{
        type: "automation:model:unsafe",
        title: gettext_noop("A model did not pass Safety"),
        body:
          plain(
            "default",
            gettext_noop(
              "{$model} failed the example \"{$example}\". It takes no new job, and no workflow that uses it is published. What is live goes on."
            ),
            model: model.name,
            example: example
          ),
        icon: "hero-shield-exclamation",
        severity: :error,
        link: Routes.evals_path(),
        source: "mishka_automation",
        metadata: %{"model_id" => model.id}
      },
      site_id: model.site_id,
      tenant_permissions: ModelProvider.writers()
    )

    :ok
  end
end
