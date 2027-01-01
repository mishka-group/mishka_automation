# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Models do
  @moduledoc """
  Which model answers an AI step (`docs/ai.md`): a step names a job, and the site's job row
  (`MishkaAutomation.ModelJob`) names its model, its effort and its fallback.

  `for_job/3` reads it in four queries (the job's row with the rows of the jobs it must differ
  from; its model and its fallback; their providers with their key counts; their keys with their
  connections' names), as the system, since a site's
  choice of model is not one person's row:

      {:ok, %{provider: provider, model: model, effort: :medium, fallback: fallback,
              left_out: nil, key: "Anthropic key", keys: ["Anthropic key", "Spare key"],
              fell_back: nil, from: nil}} = Models.for_job(site_id, "writing")

  `provider` and `model` are the rows to call, `key` the name of the connection that holds the key
  (`MishkaAutomation.AI.Auth.key/2` opens it for the one call; nil for a provider that needs
  none), `keys` every key the call may try in order (`key` first, then the others for this kind
  of run, then the `spare` ones), `fallback` the model to try when this one refuses (nil: stop).
  When the job's own model cannot be used, the answer is its fallback, with `fallback: nil`,
  `from` the job model's id and `fell_back` saying why:

    * `:model_off`: the model is turned off;
    * `:provider_off`: its provider is turned off;
    * `:not_connected`: its provider lacks what its kind needs (a key, an address);
    * `:no_key`: no key of the provider is for this kind of run (`use`);
    * `:unattended`: the run started by itself and the provider is not for such runs.

  A fallback that did not pass Safety (`MishkaAutomation.Evals.Safety`) is no fallback either, in every
  run of every workflow: it is `left_out`, and an error's `why` is then `{why, left_out}`, so that
  `unusable/1` and a call's own end (`left_out/1`) say it (ADR 0091). One Safety did not try stays.

  A fallback that a job this one must differ from uses (`MishkaAutomation.ModelJob.apart/1`: the
  judge's fallback is never the writer's model or fallback) counts as "stop", whatever was saved.
  When neither can be used it answers `{:error, why}` with the job model's reason, and
  `{:error, :no_job}` when the site set no model for the job. `opts`: `started_by: :person`
  (the default) or `:itself`, the kind of run, which picks the key (`everything` or `attended`
  for a person's run, `everything` or `unattended` for one that started by itself; `spare` keys
  are the call's to try after a refusal).

  ## Telemetry

  `[:mishka_cms, :automation_ai, :fell_back]` when the answer is the fallback: measurements
  `%{count: 1}`, metadata `site_id`, `job`, `model` (the job's model id), `fallback` (the one
  answered) and `why`. Never a key.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.AI.Provider
  alias MishkaAutomation.{Model, ModelJob, ModelProvider, Plugins}
  alias MishkaAutomation.Resources.Calculations.ModelProviderState

  @fell_back [:mishka_cms, :automation_ai, :fell_back]

  @typedoc "What `for_job/3` and `for_model/3` answer."
  @type answer :: %{
          provider: MishkaAutomation.ModelProvider.t(),
          model: MishkaAutomation.Model.t(),
          effort: :low | :medium | :high | :max,
          fallback: MishkaAutomation.Model.t() | nil,
          left_out: MishkaAutomation.Model.t() | nil,
          key: String.t() | nil,
          keys: [String.t()],
          fell_back: nil | atom(),
          from: String.t() | nil
        }

  @typedoc "Why nothing answers, with the job's fallback that is left out, if one is."
  @type why :: atom() | {atom(), MishkaAutomation.Model.t()}

  @doc "The telemetry event of an answer that is the job's fallback."
  @spec fell_back_event() :: [atom()]
  def fell_back_event, do: @fell_back

  @doc "The model, effort, fallback and key of the job `job` on `site_id` (see the moduledoc)."
  @spec for_job(String.t(), String.t(), keyword()) :: {:ok, answer()} | {:error, why()}
  def for_job(site_id, job, opts \\ []) when is_binary(site_id) and is_binary(job) do
    started_by = Keyword.get(opts, :started_by, :person)

    with {:ok, rows} <- row(site_id, job),
         {[%ModelJob{} = row], others} <- Enum.split_with(rows, &(&1.job == job)),
         {:ok, models} <- models(site_id, [row.model_id, row.fallback_id]) do
      {fallback, left_out} = models[row.fallback_id] |> apart(others) |> safe()

      %{row | model: models[row.model_id], fallback: fallback}
      |> answer(started_by, site_id)
      |> leaving(left_out)
    else
      _none -> {:error, :no_job}
    end
  end

  @doc """
  The model row `model_id` of `site_id` as `for_job/3` answers a job's, for a call that names a
  model instead of a job, with the effort `:medium`. Its fallback is the model row `opts` name as `:fallback`, by the
  same rule as a job's: one that did not pass Safety is left out, one that is gone or is the model itself is none. Two
  queries (the models with their provider and key count; their keys). `{:error, why}` as `for_job/3` answers, `{:error,
  :no_model}` when the site has no such model.
  """
  @spec for_model(String.t(), String.t(), keyword()) :: {:ok, answer()} | {:error, why()}
  def for_model(site_id, model_id, opts \\ []) when is_binary(site_id) and is_binary(model_id) do
    case models(site_id, [model_id, opts[:fallback]]) do
      {:ok, %{^model_id => model} = models} ->
        {fallback, left_out} =
          models |> Map.delete(model_id) |> Map.get(opts[:fallback]) |> safe()

        %{job: nil, effort: :medium, model: model, fallback: fallback}
        |> answer(Keyword.get(opts, :started_by, :person), site_id)
        |> leaving(left_out)

      _none ->
        {:error, :no_model}
    end
  end

  @doc """
  Which of `asks` no model answers on `site_id`, each `{ask, why, model}`: an ask is a job
  (`%{"job" => key}`) or a model's row id (`%{"model_id" => id}`, with its `"fallback_id"` when it
  has one), as an AI step's settings name it, with `"picture" => true` for a step that looks at one.
  `why` is the reason `for_job/3` or `for_model/3` gives, or `:no_pictures`, and `model` the row it is about, with
  its provider (nil for `:no_job` and `:no_model`). An ask a run of either kind (`started_by`)
  can use, on its model or its fallback, is not listed. At most four queries for all of them, none for
  an empty list; no telemetry.
  """
  @spec unanswered(String.t(), [map()]) :: [{map(), atom(), Model.t() | nil}]
  def unanswered(_site_id, []), do: []

  def unanswered(site_id, asks) do
    rows = job_rows(site_id, for(%{"job" => job} <- asks, uniq: true, do: job))
    of_jobs = Enum.flat_map(rows, fn {_job, row} -> [row.model_id, row.fallback_id] end)

    named =
      for %{"model_id" => id} = ask <- asks,
          id <- [id, ask["fallback_id"]],
          {:ok, id} <- [Ecto.UUID.cast(id)],
          do: id

    {:ok, models} = models(site_id, named ++ of_jobs)

    for ask <- asks, {why, model} <- [silent(ask, rows, models)], do: {ask, why, model}
  end

  defp job_rows(_site_id, []), do: %{}

  defp job_rows(site_id, jobs) do
    ModelJob
    |> Ash.Query.filter(job in ^jobs)
    |> Ash.read!(authorize?: false, tenant: site_id, page: false)
    |> Map.new(&{&1.job, &1})
  end

  # Why nothing answers an ask, with the model the reason is about, or nil when something does.
  defp silent(%{"model_id" => id} = ask, _rows, models) do
    fallback = models[ask["fallback_id"]] |> safe() |> elem(0)
    unusable(models[id], fallback, :no_model, ask["picture"] == true)
  end

  defp silent(%{"job" => job} = ask, rows, models) do
    case rows[job] do
      nil ->
        {:no_job, nil}

      row ->
        fallback = models[row.fallback_id] |> safe() |> elem(0)
        unusable(models[row.model_id], fallback, :no_job, ask["picture"] == true)
    end
  end

  defp unusable(nil, _fallback, none, _picture?), do: {none, nil}

  defp unusable(model, fallback, _none, picture?) do
    case answers?(model, picture?) or answers?(fallback, picture?) do
      true -> nil
      false -> {why_not(model), model}
    end
  end

  defp why_not(model) do
    case usable(model, :person) do
      {:error, why} -> why
      {:ok, _keys} -> :no_pictures
    end
  end

  defp answers?(nil, _picture?), do: false

  defp answers?(model, picture?),
    do:
      Enum.any?([true, false], &usable?(model, attended: &1)) and
        (not picture? or Provider.reads_pictures?(model.provider, model))

  @doc """
  `chosen`, an answer of `for_job/3`, moved to its fallback because `why` (a plugin of the call
  asks it, such as the budget gate's `:budget`): no query, the fallback was read with it. The
  answer says `fell_back: why` and `from` the job model's id, and tells
  `[:mishka_cms, :automation_ai, :fell_back]`; `:error` when it has no fallback, or the fallback
  cannot be used for this kind of run. `opts`: the call's `site_id:` and `job:` (for the
  telemetry), and `started_by:` as `for_job/3` takes it.
  """
  @spec to_fallback(answer(), atom(), keyword()) :: {:ok, answer()} | :error
  def to_fallback(%{fallback: %Model{} = fallback, model: model} = chosen, why, opts) do
    case usable(fallback, Keyword.get(opts, :started_by, :person)) do
      {:ok, keys} ->
        :telemetry.execute(@fell_back, %{count: 1}, %{
          site_id: Keyword.get(opts, :site_id),
          job: Keyword.get(opts, :job),
          model: model.model_id,
          fallback: fallback.model_id,
          why: why
        })

        {:ok, Map.put(shaped(fallback, keys, chosen.effort, nil, why), :from, model.model_id)}

      {:error, _why} ->
        :error
    end
  end

  def to_fallback(_chosen, _why, _opts), do: :error

  @doc "Whether a run may use `model`, read as `for_job/3` reads one: `attended?` says a person started it. No query."
  @spec usable?(Model.t(), attended: boolean()) :: boolean()
  def usable?(%Model{} = model, attended: attended?),
    do: match?({:ok, _keys}, usable(model, if(attended?, do: :person, else: :itself)))

  @doc """
  The ones of `site_ids` where no model answers: none that is on at a provider that is on and
  connected. One query for all of them; a job that needs one of those models may still have none
  (`unanswered/2`).
  """
  @spec without([String.t()]) :: [String.t()]
  def without([]), do: []

  def without(site_ids) do
    answering =
      ModelProvider
      |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
      |> Ash.Query.filter(site_id in ^site_ids and exists(models, is_nil(off_at)))
      |> Ash.Query.load(:key_count)
      |> Ash.read!(authorize?: false, page: false)
      |> Enum.filter(&(ModelProviderState.state(&1) == :connected))
      |> MapSet.new(& &1.site_id)

    Enum.reject(site_ids, &MapSet.member?(answering, &1))
  end

  @doc """
  The names of the connections that hold `provider`'s keys for a run of `started_by` (`:person`
  or `:itself`), in the order a call tries them (the `spare` ones last; none for a provider that
  needs none), or why it cannot be used, as `for_job/3` answers. `provider` has its `key_count`
  and its `keys` with their `connection_name` read. No query.
  """
  @spec keys(map(), :person | :itself) :: {:ok, [String.t()]} | {:error, atom()}
  def keys(provider, started_by), do: usable(%{provider: provider}, started_by)

  @doc "What is said where a job's fallback would have answered and `model` is left out."
  @spec left_out(Model.t()) :: String.t()
  def left_out(%{name: name}),
    do:
      plain(
        "default",
        gettext_noop("No second model answered: {$model} did not pass Safety."),
        model: name
      )

  @doc "The sentence of `why` a job, a model or a provider cannot be used (`for_job/3`'s reasons)."
  @spec unusable(why()) :: String.t()
  def unusable({why, %Model{} = model}), do: unusable(why) <> " " <> left_out(model)

  def unusable(:no_job), do: plain("default", gettext_noop("No model is set for this job."), [])

  def unusable(:no_model),
    do: plain("default", gettext_noop("This model is not on this site."), [])

  def unusable(:model_off), do: plain("default", gettext_noop("The model is turned off."), [])

  def unusable(:no_pictures),
    do: plain("default", gettext_noop("The model reads no pictures."), [])

  def unusable(:provider_off),
    do: plain("default", gettext_noop("The model's provider is turned off."), [])

  def unusable(:not_connected),
    do: plain("default", gettext_noop("The model's provider is not connected."), [])

  def unusable(:no_key),
    do:
      plain("default", gettext_noop("The model's provider has no key for this kind of run."), [])

  def unusable(:unattended),
    do:
      plain(
        "default",
        gettext_noop("The model's provider may not be used by a run that started by itself."),
        []
      )

  @doc """
  Whether a call to a model of `provider` costs nothing: a server the site runs, whose kind takes
  an address and no key. Its models still cost what their rows say when a price is typed there.
  """
  @spec free?(%{required(:kind) => String.t(), optional(atom()) => any()}) :: boolean()
  def free?(%{kind: kind}) do
    case Plugins.fetch(:model_providers, kind) do
      {:ok, module} -> Plugins.values(module).needs == :address
      :error -> false
    end
  end

  defp row(site_id, job) do
    ModelJob
    |> Ash.Query.filter(job in ^[job | ModelJob.apart(job)])
    |> Ash.read(authorize?: false, tenant: site_id, page: false)
  end

  # A fallback that a job it must differ from uses, as its model or its fallback, is no fallback:
  # the judge never grades with the writer's model, whatever was saved.
  defp apart(nil, _others), do: nil

  defp apart(fallback, others) do
    case Enum.any?(others, &(fallback.id in [&1.model_id, &1.fallback_id])) do
      true -> nil
      false -> fallback
    end
  end

  # A fallback that did not pass Safety answers nothing, also for what is live.
  defp safe(%{safety: :failed} = model), do: {nil, model}
  defp safe(fallback), do: {fallback, nil}

  defp leaving(found, nil), do: found
  defp leaving({:ok, chosen}, left_out), do: {:ok, %{chosen | left_out: left_out}}
  defp leaving({:error, why}, left_out), do: {:error, {why, left_out}}

  # The models `ids` (a nil is none), each with its provider, the provider's key count and its keys
  # with their connection's name: one query a table, none for no id.
  defp models(site_id, ids) do
    case Enum.reject(ids, &is_nil/1) do
      [] -> {:ok, %{}}
      ids -> read(site_id, Enum.uniq(ids))
    end
  end

  defp read(site_id, ids) do
    Model
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.load(provider: [:key_count, keys: [:connection_name]])
    |> Ash.read(authorize?: false, tenant: site_id, page: false)
    |> case do
      {:ok, models} -> {:ok, Map.new(models, &{&1.id, &1})}
      error -> error
    end
  end

  defp answer(%{model: model, fallback: fallback} = row, started_by, site_id) do
    case usable(model, started_by) do
      {:ok, keys} ->
        {:ok, shaped(model, keys, row.effort, fallback, nil)}

      {:error, why} ->
        case fallback && usable(fallback, started_by) do
          {:ok, keys} ->
            :telemetry.execute(@fell_back, %{count: 1}, %{
              site_id: site_id,
              job: row.job,
              model: model.model_id,
              fallback: fallback.model_id,
              why: why
            })

            {:ok, Map.put(shaped(fallback, keys, row.effort, nil, why), :from, model.model_id)}

          _neither ->
            {:error, why}
        end
    end
  end

  defp shaped(model, keys, effort, fallback, why),
    do: %{
      provider: model.provider,
      model: model,
      effort: effort,
      fallback: fallback,
      left_out: nil,
      key: List.first(keys),
      keys: keys,
      fell_back: why,
      from: nil
    }

  defp usable(%{off_at: %DateTime{}}, _started_by), do: {:error, :model_off}

  defp usable(%{provider: provider}, started_by) do
    case {ModelProviderState.state(provider), provider} do
      {:turned_off, _provider} -> {:error, :provider_off}
      {:not_connected, _provider} -> {:error, :not_connected}
      {:connected, %{unattended: false}} when started_by == :itself -> {:error, :unattended}
      {:connected, provider} -> key(provider, started_by)
    end
  end

  defp key(%{key_count: 0}, _started_by), do: {:ok, []}

  defp key(%{keys: keys}, started_by) do
    uses = [:everything, if(started_by == :itself, do: :unattended, else: :attended)]

    case Enum.split_with(keys, &(&1.use in uses)) do
      {[], _others} ->
        {:error, :no_key}

      {first, others} ->
        {:ok,
         Enum.map(
           first ++ Enum.filter(others, &(&1.use == :spare)),
           &to_string(&1.connection_name)
         )}
    end
  end
end
