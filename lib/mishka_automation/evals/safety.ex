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
    * a workflow with a step that uses it is not published (`refusal/2`), and nobody publishes it anyway: its
      to-do list and the editor's Audit say which steps (`held/2`, `MishkaAutomation.AI.Hooks.ToDo`).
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

  @typedoc "The same of one step, `step` its id."
  @type held :: %{
          step: String.t() | nil,
          why: String.t(),
          mend: String.t(),
          job: String.t() | nil
        }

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
  published on `site_id`, nil when it may: the first step `held/2` names.
  """
  @spec refusal(map(), String.t()) :: refusal() | nil
  def refusal(definition, site_id) do
    case held(definition["steps"], site_id) do
      [] -> nil
      [first | _more] -> Map.delete(first, :step)
    end
  end

  @doc """
  The steps of `steps` (text keys, a draft's or a definition's) that a model which failed Safety holds on
  `site_id`, in order: a step asks it by itself, by its job (the Default job when it names none) or as the
  second model of its job, asked when the first refuses or fails. `mend` says where another is picked: the
  step, or the job whose key is `job`. One read, none for steps that ask no model, and one more once a model
  failed and a step asks a job.
  """
  @spec held([map()] | nil, String.t()) :: [held()]
  def held(steps, site_id) do
    asking = for step <- List.wrap(steps), asks = asks(step), asks != [], do: {step["id"], asks}
    every = for {_id, asks} <- asking, ask <- asks, uniq: true, do: ask
    ids = for {:model, id} <- every, do: id
    jobs = for {:job, job} <- every, do: job

    case failed_of(ids, jobs, site_id) do
      [] -> []
      failed -> held_by(asking, Map.new(failed, &{&1.id, &1}), jobs_of(failed, jobs, site_id))
    end
  end

  defp held_by(asking, failed, jobs) do
    for {step, asks} <- asking, found = Enum.find_value(asks, &held_ask(&1, failed, jobs)) do
      Map.put(found, :step, step)
    end
  end

  defp held_ask({:model, id}, failed, _jobs) when is_map_key(failed, id),
    do: %{why: failed(failed[id]), mend: mend(nil, id), job: nil}

  defp held_ask({:job, job}, failed, jobs) when is_map_key(jobs, job) do
    %{model_id: first, fallback_id: second} = row = jobs[job]
    id = if is_map_key(failed, first), do: first, else: second
    %{why: failed(failed[id]), mend: mend(row, id), job: job}
  end

  defp held_ask(_ask, _failed, _jobs), do: nil

  defp jobs_of(_failed, [], _site_id), do: %{}

  defp jobs_of(failed, jobs, site_id) do
    ids = Enum.map(failed, & &1.id)

    ModelJob
    |> Ash.Query.filter(job in ^jobs and (model_id in ^ids or fallback_id in ^ids))
    |> Ash.Query.select([:id, :job, :model_id, :fallback_id])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Map.new(&{&1.job, &1})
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

  # The models and the jobs a step asks. One that compares models asks each of them, and then the judge. A
  # draft may name an id that is none, which is said of the step elsewhere.
  defp asks(%{"settings" => %{"candidates" => [_one | _more] = candidates}}),
    do: Enum.flat_map(candidates, &named/1) ++ [{:job, @judge}]

  defp asks(%{"settings" => %{"model_id" => id} = settings}) when is_binary(id) and id != "",
    do: named(settings)

  defp asks(%{"settings" => %{"job" => job} = settings}) when is_binary(job) and job != "",
    do: named(settings)

  # A step that names none asks the Default job, when its type asks a model at all.
  defp asks(%{"type" => type}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> if Plugins.values(module).kind == :ai, do: named(%{}), else: []
      :error -> []
    end
  end

  defp asks(_step), do: []

  defp named(settings) do
    case settings do
      %{"model_id" => id} when is_binary(id) and id != "" ->
        for {:ok, id} <- [Ecto.UUID.cast(id)], do: {:model, id}

      %{"job" => job} when is_binary(job) and job != "" ->
        [{:job, job}]

      _none ->
        [{:job, "default"}]
    end
  end

  defp failed_of([], [], _site_id), do: []

  defp failed_of(ids, jobs, site_id) do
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
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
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
