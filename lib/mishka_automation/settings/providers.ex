# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Providers do
  @moduledoc """
  What the Settings page's Models and providers part and the Provider page draw and write, read
  from a site's rows (#255, `docs/ai.md`): its model providers (`MishkaAutomation.ModelProvider`),
  their keys (`MishkaAutomation.ModelProviderKey`), their models (`MishkaAutomation.Model`) and its
  jobs (`MishkaAutomation.ModelJob`), with the kinds the provider plugins offer
  (`MishkaAutomation.Plugins`, `:model_providers` and `:model_jobs`).

  A provider is drawn as a map (`t:provider/0`): its slug as `id` (its page's address), or the
  kind's key for a kind the site has no row of yet (`row: nil`), whose page adds the row with its
  first key or address. A provider's spend, calls, refusals and cache hits are still samples
  (`MishkaAutomation.Settings.Sample.provider_stats/1`) until the usage rows exist (#257).

  Every write goes through the rows' own actions as the person (`MishkaAutomation.Scope`): a site
  admin's on their site, a master's twin on the site they picked, so the rows' policies and
  validations decide, as for any other caller. A refusal comes back as `{:error, sentence}`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{
    Connection,
    Model,
    ModelJob,
    ModelProvider,
    ModelProviderKey,
    Plugins,
    Scope
  }

  alias MishkaAutomation.Resources.Calculations.ModelProviderState
  alias MishkaAutomation.Settings.{Sample, StandIns}
  alias MishkaGervaz.Errors

  @efforts [low: 1, medium: 2, high: 3, max: 4]

  @typedoc """
  A provider as the pages draw it: `id` (its slug, or the kind's key with no row), `row`, `kind`,
  `name`, `letter`, `tone`, `on?` (it has what its kind needs), `off?` (turned off), `needs`,
  `default?`, `address` (the host), `base_url`, `connection` (its first key's name), `keys` (its
  key rows, each with its connection), `models` (`t:model/0`) and the sample numbers `spend`,
  `cap`, `calls`, `refused` and `cache`.
  """
  @type provider :: map()

  @typedoc """
  A model as the pages draw it: `id` (the provider's id of it), `key` (its row's id), `row`,
  `name`, `good`, `price_in` and `price_out` (its own, else the price its plugin lists), `off?`,
  `conformed?`, `abilities` and the sample `calls` today.
  """
  @type model :: map()

  ## Reading

  @doc """
  The providers of `site_id`, oldest first, each with its keys and models: three queries. All
  sites (`nil`) has none: a provider is one site's.
  """
  @spec list(String.t() | nil) :: [provider()]
  def list(nil), do: []

  def list(site_id) do
    ModelProvider
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.load(loads())
    |> Ash.read!(authorize?: false, tenant: site_id, page: false)
    |> Enum.map(&shaped/1)
  end

  @doc """
  The provider `id` of `site_id`: its row by slug, else the installed kind `id` with no row yet
  (`row: nil`), else nil.
  """
  @spec find(String.t() | nil, String.t()) :: provider() | nil
  def find(nil, _id), do: nil

  def find(site_id, id) when is_binary(id) do
    ModelProvider
    |> Ash.Query.filter(slug == ^id)
    |> Ash.Query.load(loads())
    |> Ash.read_one(authorize?: false, tenant: site_id)
    |> case do
      {:ok, %ModelProvider{} = row} -> shaped(row)
      _none -> kind(id)
    end
  end

  @doc """
  The cards of the Models and providers part, from `providers` (`list/1`'s), in the order the
  kinds are installed: each kind's rows, or the kind itself, not connected (`row: nil`), when the
  site has no row of it. A kind that needs both an address and a key (the OpenAI-compatible
  "Another provider") is a provider added under its own name, so with no row it waits in "Add a
  provider" instead. Rows of a kind no longer installed come last.
  """
  @spec cards([provider()]) :: [provider()]
  def cards(providers) do
    by_kind = Enum.group_by(providers, & &1.kind)

    kinds =
      for module <- Plugins.all(:model_providers),
          card <- Map.get_lazy(by_kind, Plugins.key(module), fn -> listed_kind(module) end),
          do: card

    shown = MapSet.new(kinds, & &1.id)
    kinds ++ Enum.reject(providers, &MapSet.member?(shown, &1.id))
  end

  defp listed_kind(module) do
    case Plugins.values(module).needs do
      :both -> []
      _needs -> [kind(Plugins.key(module))]
    end
  end

  @doc """
  What "Add a provider" offers on `site_id` beside `providers` (`list/1`'s): its providers that are
  not connected yet, then each installed kind it has no row of.
  """
  @spec addable([provider()]) :: [provider()]
  def addable(providers) do
    kinds = MapSet.new(providers, & &1.kind)

    Enum.reject(providers, & &1.on?) ++
      for module <- Plugins.all(:model_providers),
          not MapSet.member?(kinds, Plugins.key(module)),
          do: kind(Plugins.key(module))
  end

  defp loads,
    do: [
      :key_count,
      keys: [:connection_name, connection: [:health]],
      models: []
    ]

  defp kind(key) do
    case Plugins.fetch(:model_providers, key) do
      {:ok, module} ->
        shaped(%ModelProvider{
          kind: key,
          name: module.info().label,
          slug: key,
          base_url: nil,
          wire: Plugins.values(module).wire,
          keys: [],
          models: [],
          key_count: 0,
          limits: %{},
          headers: %{}
        })
        |> Map.put(:row, nil)

      :error ->
        nil
    end
  end

  defp shaped(%ModelProvider{} = row) do
    values = plugin_values(row.kind)
    listed = listed(row)
    base_url = row.base_url || values[:base_url]

    %{
      id: row.slug,
      row: row,
      kind: row.kind,
      name: row.name,
      letter: row.name |> String.first() |> String.upcase(),
      tone: values[:tone] || :n,
      on?: ModelProviderState.state(%{row | turned_off_at: nil}) == :connected,
      off?: not is_nil(row.turned_off_at),
      needs: values[:needs] || :key,
      wires: Enum.uniq([values[:wire] | values[:wires] || []] -- [nil]),
      default?: row.default?,
      address: host(base_url),
      base_url: base_url,
      connection: first_key(row.keys),
      keys: row.keys,
      models: Enum.map(row.models, &model(&1, listed))
    }
    |> Map.merge(Sample.provider_stats(row.kind))
  end

  defp plugin_values(kind) do
    case Plugins.fetch(:model_providers, kind) do
      {:ok, module} -> module |> Plugins.values() |> Map.from_struct()
      :error -> %{}
    end
  end

  # The models the provider's plugin lists, by id: their names, prices and abilities.
  defp listed(row) do
    case Plugins.fetch(:model_providers, row.kind) do
      {:ok, module} ->
        row |> ModelProvider.as_map() |> module.models() |> Map.new(&{&1.id, &1})

      :error ->
        %{}
    end
  end

  defp model(%Model{} = row, listed) do
    plugin = Map.get(listed, row.model_id, %{})

    %{
      id: row.model_id,
      key: row.id,
      row: row,
      name: row.name,
      good: row.good_at || "",
      price_in: row.price_in || plugin[:price_in],
      price_out: row.price_out || plugin[:price_out],
      off?: not is_nil(row.off_at),
      conformed?: not is_nil(row.conformance_at),
      abilities: plugin[:abilities] || %{},
      calls: Sample.model_calls(row.model_id)
    }
  end

  defp first_key([%{connection_name: name} | _rest]) when not is_nil(name), do: to_string(name)
  defp first_key(_keys), do: nil

  defp host(nil), do: nil

  defp host(url) do
    case URI.parse(url) do
      %URI{host: host, port: port, scheme: scheme} when is_binary(host) ->
        if URI.default_port(scheme) == port, do: host, else: "#{host}:#{port}"

      _other ->
        url
    end
  end

  @doc "A provider's line under its name on its card: its models, or what it still needs."
  @spec sub(provider()) :: String.t()
  def sub(%{off?: true}), do: gettext("turned off")
  def sub(%{on?: false, needs: :address}), do: gettext("no address yet")
  def sub(%{on?: false}), do: gettext("no key yet")

  def sub(%{models: models, default?: default?}) do
    count =
      gettext(".input {$count :number}\n.match $count\none {{1 model}}\n* {{{$count} models}}",
        count: length(models)
      )

    if default?, do: gettext("{$models} · the default", models: count), else: count
  end

  @doc """
  How many providers of `site_id` are connected and on, in one count; none on All sites.
  """
  @spec connected_count(String.t() | nil) :: non_neg_integer()
  def connected_count(site_id), do: site_id |> list() |> Enum.count(&(&1.on? and not &1.off?))

  @doc """
  The provider of `site_id` the connection `connection_id` is a key of, or nil: one query.
  """
  @spec of_key(String.t() | nil, String.t()) :: provider() | nil
  def of_key(nil, _connection_id), do: nil

  def of_key(site_id, connection_id) do
    ModelProvider
    |> Ash.Query.filter(keys.connection_id == ^connection_id)
    |> Ash.Query.load(loads())
    |> Ash.Query.limit(1)
    |> Ash.read_one(authorize?: false, tenant: site_id)
    |> case do
      {:ok, %ModelProvider{} = row} -> shaped(row)
      _none -> nil
    end
  end

  @doc """
  The models a job may take on `providers`: on, of a provider that is on and not turned off, and
  passed their conformance test, as `{label, id}` for a select. The label is the provider's id of
  the model, with the provider's name when two providers offer the same id.
  """
  @spec job_models([provider()]) :: [{String.t(), String.t()}]
  def job_models(providers) do
    models =
      for provider <- providers,
          model <- provider.models,
          usable?(provider, model),
          do: {provider, model}

    twice =
      models
      |> Enum.frequencies_by(fn {_provider, model} -> model.id end)
      |> Map.filter(fn {_id, count} -> count > 1 end)

    for {provider, model} <- models do
      label =
        case Map.has_key?(twice, model.id) do
          true -> "#{model.id} · #{provider.name}"
          false -> model.id
        end

      {label, model.key}
    end
  end

  defp usable?(%{on?: true, off?: false}, %{off?: false, conformed?: true}), do: true
  defp usable?(_provider, _model), do: false

  # A job's model or fallback as its select draws it: the provider's id of it, marked when it
  # may no longer take a job, so a select still shows what the job uses.
  defp job_label(provider, model) do
    case {usable?(provider, model), model.conformed?} do
      {true, _conformed?} -> model.id
      {false, true} -> gettext("{$model} (off)", model: model.id)
      {false, false} -> gettext("{$model} (not tested)", model: model.id)
    end
  end

  @doc """
  Every job installed (`:model_jobs`), with what `site_id` set for it: `id` (its key), `name`,
  `sub`, `icon`, `tone`, `model` (its model's row id, nil while none is set), `model_name` (the
  provider's id of it), `effort` (1 low to 4 max), `fallback` (a model's row id, or `"stop"`), and
  the sample `calls` today. `labels` names its model and its fallback as their selects draw them
  (`%{row_id => label}`), marked "(off)" or "(not tested)" when one may no longer take a job, so
  a select still shows what the job uses. `providers` are `list/1`'s, so no model is read twice:
  one query.
  """
  @spec jobs(String.t() | nil, [provider()]) :: [map()]
  def jobs(site_id, providers) do
    rows = rows(site_id)

    names =
      for provider <- providers,
          model <- provider.models,
          into: %{},
          do: {model.key, {model.id, job_label(provider, model)}}

    for module <- Plugins.all(:model_jobs) do
      key = Plugins.key(module)
      info = module.info()
      values = Plugins.values(module)

      %{
        id: key,
        name: info.label,
        sub: info.summary,
        icon: values.icon,
        tone: values.tone,
        effort: effort_level(values.effort),
        calls: Sample.job_calls(key)
      }
      |> Map.merge(row_values(Map.get(rows, key), names))
    end
  end

  # What a job's row sets, over the job's own default effort; nothing set while it has no row.
  defp row_values(nil, _names),
    do: %{model: nil, model_name: nil, fallback: "stop", labels: %{}, row: nil}

  defp row_values(%ModelJob{} = row, names) do
    {model_name, _label} = Map.get(names, row.model_id, {nil, nil})

    %{
      model: row.model_id,
      model_name: model_name,
      effort: effort_level(row.effort),
      fallback: row.fallback_id || "stop",
      labels:
        for(
          {id, {_name, label}} <- Map.take(names, [row.model_id, row.fallback_id]),
          into: %{},
          do: {id, label}
        ),
      row: row
    }
  end

  defp rows(nil), do: %{}

  defp rows(site_id) do
    ModelJob
    |> Ash.read!(authorize?: false, tenant: site_id, page: false)
    |> Map.new(&{&1.job, &1})
  end

  @doc "An effort's level, 1 (low) to 4 (max)."
  @spec effort_level(atom()) :: 1..4
  def effort_level(effort), do: Keyword.get(@efforts, effort, 2)

  @doc "The words of an effort level, 1 to 4."
  @spec effort(1..4) :: String.t()
  def effort(1), do: gettext("low")
  def effort(2), do: gettext("medium")
  def effort(3), do: gettext("high")
  def effort(4), do: gettext("max")

  defp effort_of(level) do
    case Integer.parse(to_string(level || "")) do
      {number, ""} ->
        Enum.find_value(@efforts, :medium, fn {name, at} -> at == number && name end)

      _other ->
        nil
    end
  end

  ## Writing

  @doc """
  Saves the jobs `typed` (`%{job => %{"model", "effort", "fallback"}}`, a model's row id, 1 to 4,
  a model's row id or `"stop"`) for `site_id` as `actor`, every job in one transaction: the rows'
  rules hold against the jobs as typed, so swapping the writer's and the judge's models is one
  save. A job with no model typed, or typed as it is saved, is left as it is, so saving one job
  never refuses on another's untouched values (a fallback turned off since). Answers
  `{:ok, count}` (the jobs written) or `{:error, sentence}` with nothing saved.
  """
  @spec save_jobs(map(), String.t() | nil, map()) :: {:ok, non_neg_integer()} | {:error, term()}
  def save_jobs(_actor, nil, _typed),
    do: {:error, gettext("The jobs are one site's. Pick a site first.")}

  def save_jobs(actor, site_id, typed) do
    planned =
      for {job, %{"model" => model} = given} <- typed,
          is_binary(model) and model != "",
          into: %{} do
        {job,
         %{
           job: job,
           model_id: model,
           effort: effort_of(given["effort"]) || :medium,
           fallback_id: fallback(given["fallback"])
         }}
      end

    models =
      Map.new(planned, fn {job, params} -> {job, {params.model_id, params.fallback_id}} end)

    saved = rows(site_id)
    changed = Enum.reject(planned, fn {job, params} -> as_saved?(saved[job], params) end)

    ModelJob
    |> Ash.DataLayer.transaction(
      fn -> Enum.flat_map(changed, &saved_job(actor, site_id, &1, models)) end,
      nil,
      %{type: :custom, metadata: %{saves: :model_jobs}}
    )
    |> case do
      {:ok, notifications} ->
        Ash.Notifier.notify(notifications)
        {:ok, length(changed)}

      {:error, _sentence} = refused ->
        refused
    end
  end

  # One job's row, set in the transaction: its notifications, sent once it commits.
  defp saved_job(actor, site_id, {_job, params}, models) do
    case set_job(actor, site_id, params, models) do
      {:ok, _row, notifications} -> notifications
      {:error, error} -> Ash.DataLayer.rollback(ModelJob, sentence(error))
    end
  end

  defp as_saved?(%ModelJob{} = row, params),
    do:
      {row.model_id, row.effort, row.fallback_id} ==
        {params.model_id, params.effort, params.fallback_id}

  defp as_saved?(nil, _params), do: false

  defp fallback(id) when id in [nil, "", "stop"], do: nil
  defp fallback(id), do: id

  defp set_job(actor, site_id, params, models) do
    params = if Scope.master?(actor), do: Map.put(params, :site_id, site_id), else: params

    ModelJob
    |> Ash.Changeset.for_create(
      Scope.action(actor, :set),
      params,
      Scope.opts(actor, site_id) ++ [context: %{planned_jobs: models}]
    )
    |> Ash.create(return_notifications?: true)
  end

  @doc """
  Turns `provider` (`t:provider/0` with a row) off with `reason`, or on again, as `actor`.
  """
  @spec switch(map(), provider(), boolean(), String.t() | nil) ::
          {:ok, ModelProvider.t()} | {:error, term()}
  def switch(actor, provider, on?, reason \\ nil)

  def switch(_actor, %{row: nil}, _on?, _reason), do: {:error, :refused}

  def switch(actor, %{row: row}, on?, reason) do
    row
    |> Scope.update(:update, %{turned_off: not on?, reason: reason}, actor)
    |> refusal()
  end

  @doc """
  The words of each check of the conformance test (the `:ai_conformance` plugins), by key, as the
  Provider page names each check while the test runs.
  """
  @spec check_labels() :: %{String.t() => String.t()}
  def check_labels, do: Map.new(Plugins.all(:ai_conformance), &{Plugins.key(&1), &1.info().label})

  @doc """
  Asks the conformance test of `provider` as `actor` ("Test it", #263): the row's `:test` (a site
  admin's) or `:master_test` (a master's), which queues it in the background. `{:error, sentence}`
  when it is turned off, not connected or being tested; `{:error, %Ash.Error.Forbidden{}}` for a
  provider of another site.
  """
  @spec test(map(), provider()) :: {:ok, ModelProvider.t()} | {:error, term()}
  def test(_actor, %{row: nil}), do: {:error, :refused}
  def test(actor, %{row: row}), do: row |> Scope.update(:test, %{}, actor) |> refusal()

  @doc "Turns the model `model_id` of `provider` off or on again, as `actor`; `{:error, :refused}` when it has none of that id."
  @spec switch_model(map(), provider(), String.t(), boolean()) ::
          {:ok, Model.t()} | {:error, term()}
  def switch_model(actor, provider, model_id, on?) do
    case Enum.find(provider.models, &(&1.id == model_id)) do
      nil -> {:error, :refused}
      model -> model.row |> Scope.update(:update, %{off: not on?}, actor) |> refusal()
    end
  end

  @doc """
  The limits of `provider` as keys of a gervaz `:key_map` (`MishkaAutomation.Settings.StandInForm`)
  with its saved values: requests and tokens a minute, a monthly cap, what happens at the cap, how
  long a call may take and how many times a failed one is tried again.
  """
  @spec limits(provider()) :: %{keys: [map()], values: map()}
  def limits(provider) do
    keys = limit_keys()
    saved = ModelProvider.limits(provider.row || %{})
    %{keys: keys, values: Map.new(keys, &{&1.name, Map.get(saved, &1.name, &1.default)})}
  end

  defp limit_keys do
    [
      %{
        name: "rpm",
        type: :number,
        label: gettext("Requests a minute"),
        note: gettext("More than this wait in a queue."),
        default: 600,
        min: 1,
        max: 10_000_000
      },
      %{
        name: "tpm",
        type: :number,
        label: gettext("Tokens a minute"),
        note: gettext("In and out together."),
        default: 400_000,
        min: 1,
        max: 10_000_000
      },
      %{
        name: "cap",
        type: :number,
        label: gettext("At most, a month (USD)"),
        note: gettext("0 means no cap of its own."),
        default: 0,
        min: 0,
        max: 1_000_000
      },
      %{
        name: "at_cap",
        type: :select,
        label: gettext("When the cap is reached"),
        note: gettext("The budgets of workflows still apply first."),
        default: "fallback",
        options: [
          {gettext("Use the fallback of the job"), "fallback"},
          {gettext("Stop the step and tell its owner"), "stop"},
          {gettext("Ask the site owner with a card"), "ask"}
        ]
      },
      %{
        name: "timeout",
        type: :number,
        label: gettext("A call may take (seconds)"),
        note: gettext("Then it counts as failed."),
        default: 120,
        min: 1,
        max: 3600
      },
      %{
        name: "tries",
        type: :number,
        label: gettext("Tries after a failure"),
        note: gettext("Waiting longer each time. 0 to 5."),
        default: 2,
        min: 0,
        max: 5
      }
    ]
  end

  @doc """
  Saves the limits `values` of the provider `id` of `site_id` as `actor`: each a whole number in
  its range, or `{:error, sentence}` with nothing saved. A kind with no row has no limits yet.
  """
  @spec save_limits(map(), String.t() | nil, String.t(), map()) ::
          {:ok, ModelProvider.t()} | {:error, term()}
  def save_limits(actor, site_id, id, values) do
    with %{row: %ModelProvider{} = row} <- find(site_id, id) || {:error, :refused},
         {:ok, kept} <- StandIns.checked_values(limit_keys(), values) do
      row |> Scope.update(:update, %{limits: kept}, actor) |> refusal()
    else
      %{row: nil} -> {:error, gettext("Connect it first, then set its limits.")}
      error -> error
    end
  end

  @doc """
  The answers of "Set it up" for `provider`, as keys of a gervaz `:key_map`: its name, its address
  (needed when its kind has none), the wire its address speaks when its kind takes more than one,
  and whether runs that start by themselves may use it.
  """
  @spec setup(provider()) :: %{keys: [map()], values: map()}
  def setup(provider) do
    keys =
      [
        %{name: "name", type: :text, label: gettext("Name"), default: provider.name, span: 2},
        %{
          name: "base_url",
          type: :text,
          label: gettext("Address"),
          note: address_note(provider),
          default: (provider.row && provider.row.base_url) || "",
          span: 2
        },
        match?([_, _ | _], provider.wires) &&
          %{
            name: "wire",
            type: :select,
            label: gettext("It speaks"),
            default: to_string((provider.row && provider.row.wire) || hd(provider.wires)),
            options: Enum.map(provider.wires, &{wire_label(&1), to_string(&1)})
          },
        %{
          name: "unattended",
          type: :toggle,
          label: gettext("Runs that start by themselves may use it"),
          default: (provider.row && provider.row.unattended) || is_nil(provider.row)
        }
      ]
      |> Enum.filter(&is_map/1)

    %{keys: keys, values: Map.new(keys, &{&1.name, &1.default})}
  end

  defp address_note(%{needs: needs}) when needs in [:address, :both],
    do: gettext("Where it answers, such as http://localhost:11434/v1. Needed.")

  defp address_note(_provider), do: gettext("Leave it empty to use the provider's own address.")

  defp wire_label(:anthropic), do: gettext("The Anthropic Messages API")
  defp wire_label(:openai_chat), do: gettext("OpenAI chat completions")
  defp wire_label(:openai_responses), do: gettext("The OpenAI Responses API")
  defp wire_label(:google), do: gettext("The Gemini API")

  @doc """
  Saves "Set it up" for the provider `id` of `site_id` as `actor` (`setup/1`'s keys): the row is
  made when the kind has none yet. Answers `{:ok, row}` or `{:error, sentence}`.
  """
  @spec save_setup(map(), String.t() | nil, String.t(), map()) ::
          {:ok, ModelProvider.t()} | {:error, term()}
  def save_setup(_actor, nil, _id, _values),
    do: {:error, gettext("A provider is one site's. Pick a site first.")}

  def save_setup(actor, site_id, id, values) do
    params =
      %{
        name: blank(values["name"]),
        base_url: blank(values["base_url"]),
        unattended: values["unattended"] in [true, "true", "on"]
      }
      |> put_wire(values["wire"])

    case find(site_id, id) do
      nil -> {:error, :refused}
      %{row: nil, kind: kind} -> create(actor, site_id, Map.put(params, :kind, kind))
      %{row: row} -> row |> Scope.update(:update, params, actor) |> refusal()
    end
  end

  defp put_wire(params, wire) when is_binary(wire) and wire != "" do
    case Enum.find(~w(anthropic openai_chat openai_responses google)a, &(to_string(&1) == wire)) do
      nil -> params
      atom -> Map.put(params, :wire, atom)
    end
  end

  defp put_wire(params, _wire), do: params

  defp blank(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      kept -> kept
    end
  end

  defp blank(_value), do: nil

  defp create(actor, site_id, params),
    do: ModelProvider |> Scope.create(:create, params, actor, site_id) |> refusal()

  @doc """
  Makes `connection`, a connection of `site_id`, a key of the provider `id`, as `actor`; the row is
  made first for a kind with none yet. Answers the provider's row.
  """
  @spec add_key(map(), String.t() | nil, String.t(), Connection.t()) ::
          {:ok, ModelProvider.t()} | {:error, term()}
  def add_key(actor, site_id, id, %Connection{} = connection) do
    with %{} = provider <- find(site_id, id) || {:error, :refused},
         {:ok, row} <- row_of(actor, site_id, provider),
         {:ok, _key} <-
           ModelProviderKey
           |> Scope.create(
             :add,
             %{provider_id: row.id, connection_id: connection.id, order: length(provider.keys)},
             actor,
             site_id
           )
           |> refusal() do
      {:ok, row}
    end
  end

  @doc """
  The name a new key of `provider` starts with in its form on `site_id`: "<provider> key", or the
  first of "<provider> key 2", "<provider> key 3", … that no connection of the site holds yet (a
  connection's name is the site's own, whatever its case), so the name typed for you is never
  refused. One query; on All sites (`nil`) the first.
  """
  @spec key_name(String.t() | nil, provider()) :: String.t()
  def key_name(site_id, %{name: provider}) do
    names =
      [plain("default", gettext_noop("{$provider} key"), provider: provider)]
      |> Kernel.++(
        Enum.map(
          2..99,
          &plain("default", gettext_noop("{$provider} key {$n}"), provider: provider, n: &1)
        )
      )
      |> Enum.map(&String.slice(&1, 0, 40))

    taken = taken_names(site_id, names)
    Enum.find(names, hd(names), &(not MapSet.member?(taken, String.downcase(&1))))
  end

  defp taken_names(nil, _names), do: MapSet.new()

  defp taken_names(site_id, names) do
    Connection
    |> Ash.Query.filter(name in ^names)
    |> Ash.Query.select([:id, :name])
    |> Ash.read!(authorize?: false, tenant: site_id, page: false)
    |> MapSet.new(&(&1.name |> to_string() |> String.downcase()))
  end

  defp row_of(_actor, _site_id, %{row: %ModelProvider{} = row}), do: {:ok, row}
  defp row_of(actor, site_id, %{row: nil, kind: kind}), do: create(actor, site_id, %{kind: kind})

  @doc """
  Adds a model to the provider `id` of `site_id` by its id, as `actor`: one its plugin lists takes
  the plugin's name; one it does not list is added by hand. `values` holds `model_id` and
  `good_at`. It cannot take a job until its conformance test passes (#263).
  """
  @spec add_model(map(), String.t() | nil, String.t(), map()) ::
          {:ok, Model.t()} | {:error, term()}
  def add_model(actor, site_id, id, values) do
    model_id = blank(values["model_id"])

    with %{row: %ModelProvider{} = row} = provider <- find(site_id, id) || {:error, :refused},
         true <- is_binary(model_id) || {:error, gettext("Type the model's id.")} do
      params = %{
        provider_id: row.id,
        model_id: model_id,
        good_at: blank(values["good_at"]),
        added_by_hand?: not Enum.any?(listed_ids(provider), &(&1 == model_id))
      }

      Model |> Scope.create(:add, params, actor, site_id) |> refusal()
    else
      %{row: nil} -> {:error, gettext("Connect it first, then add its models.")}
      error -> error
    end
  end

  defp listed_ids(%{row: row}), do: row |> listed() |> Map.keys()

  @doc "The answers of \"Add a model\": its id and what it is good at."
  @spec model_keys() :: %{keys: [map()], values: map()}
  def model_keys do
    keys = [
      %{
        name: "model_id",
        type: :text,
        label: gettext("Its id"),
        note: gettext("As the provider names it, such as claude-opus-5-5."),
        default: "",
        span: 2
      },
      %{
        name: "good_at",
        type: :text,
        label: gettext("Good at"),
        note: gettext("A few words a page shows under its name."),
        default: "",
        span: 2
      }
    ]

    %{keys: keys, values: Map.new(keys, &{&1.name, &1.default})}
  end

  defp refusal({:ok, _row} = ok), do: ok
  defp refusal({:error, error}), do: {:error, sentence(error)}

  # The first error of an Ash refusal as one whole sentence, for a toast or a form: its vars
  # filled in, a phrase led by its field's name and ended with a period. A policy's refusal stays
  # itself.
  defp sentence(%Ash.Error.Forbidden{} = error), do: error

  defp sentence(%{errors: [_ | _] = errors}),
    do: Enum.find_value(errors, gettext("This was not saved."), &said/1)

  defp sentence(sentence) when is_binary(sentence), do: sentence
  defp sentence(_error), do: gettext("This was not saved.")

  defp said(%{message: message, field: :model_id} = error) when is_binary(message) do
    message
    |> Errors.translate_error(Map.get(error, :vars))
    |> Errors.label_message(gettext("The model id"))
    |> ended()
  end

  defp said(%{message: message} = error) when is_binary(message) do
    message
    |> Errors.field_message(Map.get(error, :vars), Map.get(error, :field), nil)
    |> ended()
  end

  defp said(_error), do: nil

  defp ended(said) do
    case Errors.sentence?(said) do
      true -> said
      false -> said <> "."
    end
  end
end
