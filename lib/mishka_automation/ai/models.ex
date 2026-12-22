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
              key: "Anthropic key", keys: ["Anthropic key", "Spare key"], fell_back: nil,
              from: nil}} = Models.for_job(site_id, "writing")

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

  alias MishkaAutomation.{Model, ModelJob, Plugins}
  alias MishkaAutomation.Resources.Calculations.ModelProviderState

  @fell_back [:mishka_cms, :automation_ai, :fell_back]

  @typedoc "What `for_job/3` and `for_model/3` answer."
  @type answer :: %{
          provider: MishkaAutomation.ModelProvider.t(),
          model: MishkaAutomation.Model.t(),
          effort: :low | :medium | :high | :max,
          fallback: MishkaAutomation.Model.t() | nil,
          key: String.t() | nil,
          keys: [String.t()],
          fell_back: nil | atom(),
          from: String.t() | nil
        }

  @doc "The telemetry event of an answer that is the job's fallback."
  @spec fell_back_event() :: [atom()]
  def fell_back_event, do: @fell_back

  @doc "The model, effort, fallback and key of the job `job` on `site_id` (see the moduledoc)."
  @spec for_job(String.t(), String.t(), keyword()) :: {:ok, answer()} | {:error, atom()}
  def for_job(site_id, job, opts \\ []) when is_binary(site_id) and is_binary(job) do
    started_by = Keyword.get(opts, :started_by, :person)

    with {:ok, rows} <- row(site_id, job),
         {[%ModelJob{} = row], others} <- Enum.split_with(rows, &(&1.job == job)),
         {:ok, models} <- models(site_id, row) do
      answer(
        %{row | model: models[row.model_id], fallback: apart(models[row.fallback_id], others)},
        started_by,
        site_id
      )
    else
      _none -> {:error, :no_job}
    end
  end

  @doc """
  The model row `model_id` of `site_id` as `for_job/3` answers a job's, for a call that names a
  model instead of a job: no fallback, the effort `:medium`. Two queries (the model with its
  provider and key count; its keys). `{:error, why}` as `for_job/3` answers, `{:error,
  :no_model}` when the site has no such model.
  """
  @spec for_model(String.t(), String.t(), keyword()) :: {:ok, answer()} | {:error, atom()}
  def for_model(site_id, model_id, opts \\ []) when is_binary(site_id) and is_binary(model_id) do
    case models(site_id, %{model_id: model_id, fallback_id: nil}) do
      {:ok, %{^model_id => model}} ->
        answer(
          %{job: nil, effort: :medium, model: model, fallback: nil},
          Keyword.get(opts, :started_by, :person),
          site_id
        )

      _none ->
        {:error, :no_model}
    end
  end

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
  The names of the connections that hold `provider`'s keys for a run of `started_by` (`:person`
  or `:itself`), in the order a call tries them (the `spare` ones last; none for a provider that
  needs none), or why it cannot be used, as `for_job/3` answers. `provider` has its `key_count`
  and its `keys` with their `connection_name` read. No query.
  """
  @spec keys(map(), :person | :itself) :: {:ok, [String.t()]} | {:error, atom()}
  def keys(provider, started_by), do: usable(%{provider: provider}, started_by)

  @doc "The sentence of `why` a job, a model or a provider cannot be used (`for_job/3`'s reasons)."
  @spec unusable(atom()) :: String.t()
  def unusable(:no_job), do: plain("default", gettext_noop("No model is set for this job."), [])

  def unusable(:no_model),
    do: plain("default", gettext_noop("This model is not on this site."), [])

  def unusable(:model_off), do: plain("default", gettext_noop("The model is turned off."), [])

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
  @spec free?(%{kind: String.t()}) :: boolean()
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

  # The job's model and its fallback, each with its provider, the provider's key count and its keys
  # with their connection's name: one query a table.
  defp models(site_id, %{model_id: model_id, fallback_id: fallback_id}) do
    ids = Enum.reject([model_id, fallback_id], &is_nil/1)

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
