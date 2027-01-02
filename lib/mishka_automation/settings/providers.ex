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
  first key or address. A provider's spend, calls, refusals and cache hits are the usage rows'
  (`MishkaAutomation.Spend.Page.provider/4`, #264).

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
    Scope,
    Spend
  }

  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.Resources.Calculations.ModelProviderState
  alias MishkaCmsCore.Localized
  alias MishkaGervaz.Errors

  @efforts [low: 1, medium: 2, high: 3, max: 4]
  @long_input 200_000
  @prices [:price_in, :price_out, :price_cache_read, :price_cache_write]

  @typedoc """
  A provider as the pages draw it: `id` (its slug, or the kind's key with no row), `row`, `kind`,
  `name`, `letter`, `tone`, `on?` (it has what its kind needs), `off?` (turned off),
  `failed?` (its last test did not pass and leaves no model of it proved to work), `needs`,
  `address` (the host), `base_url`, `connection` (its first key's name), `keys` (its key rows,
  each with its connection) and `models` (`t:model/0`). Its numbers are the usage
  rows' (`MishkaAutomation.Spend.Page.provider/4`), read by its page.
  """
  @type provider :: map()

  @typedoc "Why a save of the jobs was refused: the job, the row id of its refused model and the sentence."
  @type refusal :: %{job: String.t(), model_id: String.t() | nil, sentence: String.t()}

  @typedoc """
  A model as the pages draw it: `id` (the provider's id of it), `key` (its row's id), `row`,
  `name`, `good`, `price_in`, `price_out`, `price_cache_read` and `price_cache_write` (its
  own, else the price its plugin lists; a cache read with neither costs its own price in),
  `listed_in` and `listed_out` (the plugin's), `off?`, `conformed?`, `unsafe` (why, when it did not pass Safety), `abilities` (the plugin's,
  `long_input` when its context window holds 200,000 tokens), `checks` (what each check of its
  last conformance test answered) and `added_by_hand?`. Its calls today are the usage rows'
  (`MishkaAutomation.Spend.Page.model_calls/5`), read by the Models tab.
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
  The providers of `site_id` that are connected and on, oldest first, each with its models and
  with no key (`keys: []`): two queries. None on All sites.
  """
  @spec connected(String.t() | nil) :: [provider()]
  def connected(nil), do: []

  def connected(site_id) do
    ModelProvider
    |> Ash.Query.filter(is_nil(turned_off_at))
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.load([:key_count, models: []])
    |> Ash.read!(authorize?: false, tenant: site_id, page: false)
    |> Enum.map(&shaped(%{&1 | keys: []}))
    |> Enum.filter(& &1.on?)
  end

  @doc "`connected/1` of each of `site_ids` for a `master`, in the same two queries however many they are."
  @spec connected_on(map(), [String.t()]) :: %{optional(String.t()) => [provider()]}
  def connected_on(master, site_ids) do
    opts = [actor: master, authorize?: false]

    ModelProvider
    |> Ash.Query.for_read(:master_read, %{}, opts)
    |> Ash.Query.filter(site_id in ^site_ids and is_nil(turned_off_at))
    |> Ash.Query.load([:key_count, models: Ash.Query.for_read(Model, :master_read, %{}, opts)])
    |> Ash.read!(page: false)
    |> Enum.group_by(& &1.site_id, &shaped(%{&1 | keys: []}))
    |> Map.new(fn {site_id, providers} -> {site_id, Enum.filter(providers, & &1.on?)} end)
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
  What "Add a provider" offers beside `providers` (`list/1`'s): the ones that are not connected yet,
  then each installed kind there is no row of. A kind at an address of its own is offered again and
  again: a site may run one server for chat and another for speech.
  """
  @spec addable([provider()]) :: [provider()]
  def addable(providers) do
    kinds = MapSet.new(providers, & &1.kind)

    Enum.reject(providers, & &1.on?) ++
      for module <- Plugins.all(:model_providers),
          own_address?(module) or not MapSet.member?(kinds, Plugins.key(module)),
          do: kind(Plugins.key(module))
  end

  defp own_address?(module), do: Plugins.values(module).needs in [:address, :both]

  @doc "Whether `site_id` has a provider of `kind`, so the next one of it needs a name of its own. One query."
  @spec any_of?(String.t() | nil, String.t()) :: boolean()
  def any_of?(nil, _kind), do: false

  def any_of?(site_id, of_kind) do
    ModelProvider
    |> Ash.Query.filter(kind == ^of_kind)
    |> Ash.exists?(authorize?: false, tenant: site_id)
  end

  @doc """
  Whether `provider` is one a person added at an address of its own, so it may be removed again
  (`remove/2`). A hosted provider is turned off instead.
  """
  @spec removable?(provider()) :: boolean()
  def removable?(%{row: %ModelProvider{}, needs: needs}), do: needs in [:address, :both]
  def removable?(_provider), do: false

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
      failed?: failed?(row),
      needs: values[:needs] || :key,
      wires: Enum.uniq([values[:wire] | values[:wires] || []] -- [nil]),
      address: host(base_url),
      base_url: base_url,
      connection: first_key(row.keys),
      keys: row.keys,
      models: Enum.map(row.models, &model(&1, listed))
    }
  end

  # Its last test did not pass, and it never passed one, or the test reached no model at all (its
  # key, its address or a slow down stopped it): no page calls it connected. A model that failed
  # beside ones that passed leaves it connected.
  defp failed?(%{last_test: %{"outcome" => outcome} = last, conformance_at: passed_at})
       when outcome != "passed",
       do: is_nil(passed_at) or last["tested"] == 0

  defp failed?(_row), do: false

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
      good: good(row, plugin),
      price_in: row.price_in || plugin[:price_in],
      price_out: row.price_out || plugin[:price_out],
      price_cache_read: row.price_cache_read || plugin[:price_cache_read] || row.price_in,
      price_cache_write: row.price_cache_write || plugin[:price_cache_write],
      listed_in: plugin[:price_in],
      listed_out: plugin[:price_out],
      off?: not is_nil(row.off_at),
      conformed?: not is_nil(row.conformance_at),
      unsafe: Safety.failed(row),
      abilities: Map.put(plugin[:abilities] || %{}, :long_input, long?(plugin[:context])),
      checks: row.checks || [],
      added_by_hand?: row.added_by_hand?,
      inserted_at: row.inserted_at
    }
  end

  # What the site typed, else the plugin's words for it; a model it does not list was added by hand.
  defp good(%{good_at: good}, _plugin) when is_binary(good), do: good
  defp good(_row, %{good_at: good}) when is_binary(good), do: good
  defp good(%{added_by_hand?: true}, _plugin), do: gettext("Added by hand")
  defp good(_row, _plugin), do: ""

  defp long?(context), do: is_integer(context) and context >= @long_input

  defp first_key([%{connection_name: name} | _rest]) when not is_nil(name), do: to_string(name)
  defp first_key(_keys), do: nil

  @doc """
  The host of `url`, with its port when that is not the scheme's own: how a page names an address.

      iex> MishkaAutomation.Settings.Providers.host("http://localhost:11434/v1")
      "localhost:11434"
      iex> MishkaAutomation.Settings.Providers.host("https://models.example.com/v1")
      "models.example.com"
  """
  @spec host(String.t() | nil) :: String.t() | nil
  def host(nil), do: nil

  def host(url) do
    case URI.parse(url) do
      %URI{host: host, port: port, scheme: scheme} when is_binary(host) ->
        if URI.default_port(scheme) == port, do: host, else: "#{host}:#{port}"

      _other ->
        url
    end
  end

  @doc """
  What "Comes from the plugin" says on the page of a provider of `kind`: "AI steps and budgets"
  for the core's providers (the AI plugin, #74), the kind's own label for one a
  third-party plugin adds, and the kind itself for a kind no plugin answers now.
  """
  @spec plugin_name(String.t()) :: String.t()
  def plugin_name(kind) do
    case Plugins.fetch(:model_providers, kind) do
      {:ok, module} ->
        if module in Plugins.core(:model_providers),
          do: gettext("AI steps and budgets"),
          else: module.info().label

      :error ->
        kind
    end
  end

  @doc "A provider's line under its name on its card: its models, or what it still needs."
  @spec sub(provider()) :: String.t()
  def sub(%{off?: true}), do: gettext("turned off")
  def sub(%{on?: false, needs: :address}), do: gettext("no address yet")
  def sub(%{on?: false}), do: gettext("no key yet")

  def sub(%{models: models}),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 model}}\n* {{{$count} models}}",
        count: length(models)
      )

  @doc """
  How many providers of `site_id` are connected and on (`connected/1`); none on All sites.
  """
  @spec connected_count(String.t() | nil) :: non_neg_integer()
  def connected_count(site_id), do: site_id |> connected() |> length()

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
  The `models` whose name or id holds every word of `text`, in any case; all of them with no text.
  It reads nothing. A list of another shape says the words of one with `said`.

      iex> models = [%{id: "gpt-5.5", name: "GPT-5.5"}, %{id: "gpt-5.5-mini", name: "GPT-5.5 mini"}]
      iex> for %{id: id} <- MishkaAutomation.Settings.Providers.found(models, "MINI gpt"), do: id
      ["gpt-5.5-mini"]
      iex> length(MishkaAutomation.Settings.Providers.found(models, nil))
      2
  """
  @spec found([entry], String.t() | nil, (entry -> String.t())) :: [entry] when entry: term()
  def found(models, text, said \\ &"#{&1.name} #{&1.id}")
  def found(models, nil, _said), do: models

  def found(models, text, said) when is_binary(text) do
    words = text |> String.downcase() |> String.split()

    Enum.filter(models, fn model ->
      held = model |> said.() |> String.downcase()
      Enum.all?(words, &String.contains?(held, &1))
    end)
  end

  @doc """
  The models a job may take on `providers`: on, of a provider that is on and not turned off, and
  passed their conformance test, as `{label, id}` for a select. The label is the provider's id of
  the model, with the provider's name when two providers offer the same id.
  """
  @spec job_models([provider()], keyword()) :: [{String.t(), String.t()}]
  def job_models(providers, opts \\ []) do
    models =
      for provider <- providers,
          model <- provider.models,
          usable?(provider, if(opts[:unsafe], do: %{model | unsafe: nil}, else: model)),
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

  defp usable?(%{on?: true, off?: false}, %{off?: false, conformed?: true, unsafe: nil}),
    do: true

  defp usable?(_provider, _model), do: false

  # A job's model or fallback as its select draws it: the provider's id of it, marked when it
  # may no longer take a job, so a select still shows what the job uses.
  defp job_label(provider, model) do
    case {usable?(provider, model), model.conformed?} do
      {true, _conformed?} ->
        model.id

      {false, true} when is_binary(model.unsafe) ->
        gettext("{$model} (did not pass Safety)", model: model.id)

      {false, true} ->
        gettext("{$model} (off)", model: model.id)

      {false, false} ->
        gettext("{$model} (not tested)", model: model.id)
    end
  end

  @doc """
  The models of `providers` as a select names one it still shows, `%{row_id => label}`: marked when it
  did not pass Safety, is off or was not tested.
  """
  @spec labels([provider()]) :: %{optional(String.t()) => String.t()}
  def labels(providers),
    do:
      for(
        provider <- providers,
        model <- provider.models,
        into: %{},
        do: {model.key, job_label(provider, model)}
      )

  @doc """
  Every job installed (`:model_jobs`), with what `site_id` set for it: `id` (its key), `name`,
  `sub`, `icon`, `tone`, `model` (its model's row id, nil while none is set), `model_name` (the
  provider's id of it), `effort` (1 low to 4 max) and `fallback` (a model's row id, or `"stop"`);
  its calls today are the usage rows' (`MishkaAutomation.Spend.Page.models/4`). `labels` names its model and its fallback as their selects draw them
  (`%{row_id => label}`), marked "(off)" or "(not tested)" when one may no longer take a job, so
  a select still shows what the job uses. `unsafe` says why of the one of them that did not pass Safety
  (`%{row_id => why}`, `MishkaAutomation.Evals.Safety.failed/1`): as the job's first model no workflow with
  a step on it is published, as its second one it is left out. `providers` are `list/1`'s, so no model is read twice:
  one query.
  """
  @spec jobs(String.t() | nil, [provider()]) :: [map()]
  def jobs(site_id, providers) do
    rows = rows(site_id)

    names =
      for provider <- providers,
          model <- provider.models,
          into: %{},
          do: {model.key, {model.id, job_label(provider, model), model.unsafe}}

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
        effort: effort_level(values.effort)
      }
      |> Map.merge(row_values(Map.get(rows, key), names))
    end
  end

  # What a job's row sets, over the job's own default effort; nothing set while it has no row.
  defp row_values(nil, _names),
    do: %{model: nil, model_name: nil, fallback: "stop", labels: %{}, unsafe: %{}, row: nil}

  defp row_values(%ModelJob{} = row, names) do
    own = Map.take(names, [row.model_id, row.fallback_id])
    {model_name, _label, _unsafe} = Map.get(own, row.model_id, {nil, nil, nil})

    %{
      model: row.model_id,
      model_name: model_name,
      effort: effort_level(row.effort),
      fallback: row.fallback_id || "stop",
      labels: Map.new(own, fn {id, {_name, label, _unsafe}} -> {id, label} end),
      unsafe: for({id, {_name, _label, why}} when why != nil <- own, into: %{}, do: {id, why}),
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
  save. One typed with a model and no effort keeps the effort `jobs/2` shows for it. A job typed with an empty model (`""`) loses its row, before the others are set; one with
  none typed, or typed as it is saved, is left as it is, so saving one job never refuses on
  another's untouched values (a fallback turned off since). Answers `{:ok, count}` (the jobs
  written), or an error with nothing saved: `{:error, refusal}` for the
  first job refused, in the order the jobs are drawn (`t:refusal/0`), `{:error, sentence}` with no
  site picked, or `{:error, %Ash.Error.Forbidden{}}`.
  """
  @spec save_jobs(map(), String.t() | nil, map()) ::
          {:ok, non_neg_integer()} | {:error, refusal() | String.t() | term()}
  def save_jobs(_actor, nil, _typed),
    do: {:error, gettext("The jobs are one site's. Pick a site first.")}

  def save_jobs(actor, site_id, typed) do
    saved = rows(site_id)

    planned =
      for {job, %{"model" => model} = given} <- typed,
          is_binary(model) and model != "",
          into: %{} do
        {job,
         %{
           job: job,
           model_id: model,
           effort: effort_of(given["effort"]) || shown_effort(job, saved[job]),
           fallback_id: fallback(given["fallback"])
         }}
      end

    models =
      Map.new(planned, fn {job, params} -> {job, {params.model_id, params.fallback_id}} end)

    order = :model_jobs |> Plugins.all() |> Enum.map(&Plugins.key/1)

    changed =
      planned
      |> Enum.reject(fn {job, params} -> as_saved?(saved[job], params) end)
      |> Enum.sort_by(fn {job, _params} -> Enum.find_index(order, &(&1 == job)) end)

    cleared = for {job, %{"model" => ""}} <- typed, row = saved[job], do: row

    ModelJob
    |> Ash.DataLayer.transaction(
      fn ->
        Enum.flat_map(cleared, &cleared_job(actor, &1)) ++
          Enum.flat_map(changed, &saved_job(actor, site_id, &1, models))
      end,
      nil,
      %{type: :custom, metadata: %{saves: :model_jobs}}
    )
    |> case do
      {:ok, notifications} ->
        Ash.Notifier.notify(notifications)
        {:ok, length(cleared) + length(changed)}

      {:error, _refusal} = refused ->
        refused
    end
  end

  defp shown_effort(_job, %ModelJob{effort: effort}), do: effort

  defp shown_effort(job, nil) do
    case Enum.find(Plugins.all(:model_jobs), &(Plugins.key(&1) == job)) do
      nil -> :medium
      module -> Plugins.values(module).effort
    end
  end

  # One job's row, deleted in the transaction: its notifications, sent once it commits.
  defp cleared_job(actor, row) do
    case Scope.destroy(row, :clear, actor, %{}, return_notifications?: true) do
      {:ok, notifications} -> notifications
      {:error, error} -> Ash.DataLayer.rollback(ModelJob, error)
    end
  end

  # One job's row, set in the transaction: its notifications, sent once it commits.
  defp saved_job(actor, site_id, {_job, params}, models) do
    case set_job(actor, site_id, params, models) do
      {:ok, _row, notifications} -> notifications
      {:error, error} -> Ash.DataLayer.rollback(ModelJob, job_refusal(error, params))
    end
  end

  defp job_refusal(error, params) do
    case sentence(error) do
      said when is_binary(said) ->
        %{job: params.job, model_id: refused_model(error, params), sentence: said}

      forbidden ->
        forbidden
    end
  end

  defp refused_model(%{errors: [%{field: :fallback_id} | _rest]}, params), do: params.fallback_id
  defp refused_model(_error, params), do: params.model_id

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
  Removes `provider`, one at an address of its own (`removable?/1`), with its models as `actor`; its
  usage rows and the connection of its key stay. `{:error, sentence}` says everything that uses it: the
  jobs, the workflows whose steps name a model of it, and Knowledge.
  """
  @spec remove(map(), provider()) :: :ok | {:error, term()}
  def remove(actor, %{row: row} = provider) do
    with true <- removable?(provider) || {:error, :refused},
         {:error, %{errors: [_ | _] = errors} = error} <- Scope.destroy(row, :destroy, actor) do
      {:error, in_use(error, errors)}
    end
  end

  defp in_use(%Ash.Error.Forbidden{} = error, _errors), do: error

  defp in_use(error, errors) do
    case for(%{field: :id} = each <- errors, uniq: true, do: said(each)) do
      [] -> sentence(error)
      uses -> Enum.join(uses, " ")
    end
  end

  @doc """
  The words of each check of the conformance test (the `:ai_conformance` plugins), by key, as the
  Provider page names each check while the test runs.
  """
  @spec check_labels() :: %{String.t() => String.t()}
  def check_labels, do: Map.new(Plugins.all(:ai_conformance), &{Plugins.key(&1), &1.info().label})

  @doc """
  Asks the conformance test of `provider` as `actor` ("Test it", #263): the row's `:test` (a site
  admin's) or `:master_test` (a master's), which queues it in the background, on every model that
  is on, or on the model rows `models` alone (a model just added). `{:error, sentence}`
  when it is turned off, not connected or being tested; `{:error, %Ash.Error.Forbidden{}}` for a
  provider of another site.
  """
  @spec test(map(), provider(), [String.t()] | nil) ::
          {:ok, ModelProvider.t()} | {:error, term()}
  def test(actor, provider, models \\ nil)
  def test(_actor, %{row: nil}, _models), do: {:error, :refused}

  def test(actor, %{row: row}, models),
    do: row |> Scope.update(:test, %{models: models}, actor) |> refusal()

  @doc "Turns the model `model_id` of `provider` off or on again, as `actor`; `{:error, :refused}` when it has none of that id."
  @spec switch_model(map(), provider(), String.t(), boolean()) ::
          {:ok, Model.t()} | {:error, term()}
  def switch_model(actor, provider, model_id, on?) do
    case Enum.find(provider.models, &(&1.id == model_id)) do
      nil -> {:error, :refused}
      model -> model.row |> Scope.update(:update, %{off: not on?}, actor) |> refusal()
    end
  end

  @limit_rules [
    {"rpm", 1, 100_000, :requests},
    {"tpm", 1_000, 100_000_000, :tokens},
    {"cap", 0, 100_000, :usd},
    {"timeout", 5, 900, :seconds},
    {"tries", 0, 5, :tries}
  ]
  @at_cap ~w(fallback stop ask)

  @doc """
  The limits of `provider` as its Limits tab shows them, with string keys: its saved ones, each
  left out its kind's default (`MishkaAutomation.ModelProvider.limits/1`): requests and tokens a
  minute, a monthly cap, what happens at the cap, how long a call may take and how many times a
  failed one is tried again.
  """
  @spec limits(provider()) :: map()
  def limits(%{row: nil, kind: kind}), do: ModelProvider.limits(%{kind: kind})
  def limits(%{row: row}), do: ModelProvider.limits(row)

  @doc """
  What "When the cap is reached" offers, as `{label, value}` for a select.
  """
  @spec at_cap_options() :: [{String.t(), String.t()}]
  def at_cap_options,
    do: [
      {gettext("Use the fallback of the job"), "fallback"},
      {gettext("Stop the step and tell its owner"), "stop"},
      {gettext("Ask the site owner with a card"), "ask"}
    ]

  @doc """
  The limits `values` (string keys, as typed) checked against the Limits tab's rules: each number a
  whole number in its range (requests a minute 1 to 100,000; tokens a minute 1,000 to
  100,000,000; the cap 0 to 100,000 USD; a call's time 5 to 900 seconds; tries 0 to 5) and what
  happens at the cap one of its options. `{:ok, limits}` with whole numbers, or `{:error,
  [{field, sentence}]}` naming every field that is not right.
  """
  @spec checked_limits(map()) :: {:ok, map()} | {:error, [{atom(), String.t()}]}
  def checked_limits(values) do
    checked =
      Enum.map(@limit_rules, fn {name, low, high, unit} ->
        {name, whole_in(values[name], low, high, unit)}
      end) ++ [{"at_cap", at_cap(values["at_cap"])}]

    case for({name, {:error, sentence}} <- checked, do: {String.to_existing_atom(name), sentence}) do
      [] -> {:ok, Map.new(checked, fn {name, {:ok, value}} -> {name, value} end)}
      refusals -> {:error, refusals}
    end
  end

  defp whole_in(value, low, high, unit) do
    case value |> to_string() |> String.trim() |> String.replace(",", "") |> Integer.parse() do
      {number, ""} when number >= low and number <= high ->
        {:ok, number}

      {_number, ""} ->
        {:error,
         gettext("Between {$low} and {$high} {$unit}.",
           low: grouped(low),
           high: grouped(high),
           unit: unit_word(unit)
         )}

      _other ->
        {:error, gettext("A whole number is needed.")}
    end
  end

  defp at_cap(value) when value in @at_cap, do: {:ok, value}
  defp at_cap(_value), do: {:error, gettext("Choose what happens at the cap.")}

  defp unit_word(:requests), do: gettext("requests")
  defp unit_word(:tokens), do: gettext("tokens")
  defp unit_word(:usd), do: gettext("USD")
  defp unit_word(:seconds), do: gettext("seconds")
  defp unit_word(:tries), do: gettext("tries")

  defp grouped(number),
    do:
      number
      |> Integer.to_string()
      |> String.reverse()
      |> String.graphemes()
      |> Enum.chunk_every(3)
      |> Enum.map_join(",", &Enum.join/1)
      |> String.reverse()

  @doc """
  Saves the limits `values` of the provider `id` of `site_id` as `actor` (`checked_limits/1`), or
  `{:error, [{field, sentence}]}` with nothing saved. A kind with no row has no limits yet.
  """
  @spec save_limits(map(), String.t() | nil, String.t(), map()) ::
          {:ok, ModelProvider.t()} | {:error, term()}
  def save_limits(actor, site_id, id, values) do
    with %{row: %ModelProvider{} = row} <- find(site_id, id) || {:error, :refused},
         {:ok, kept} <- checked_limits(values) do
      row |> Scope.update(:update, %{limits: kept}, actor) |> refusal()
    else
      %{row: nil} -> {:error, gettext("Connect it first, then set its limits.")}
      error -> error
    end
  end

  @doc """
  The wires `provider` may speak as `{label, value}` for a select: its kind's own first, then the
  others it takes. Empty for a kind that speaks only one.
  """
  @spec wire_options(provider()) :: [{String.t(), String.t()}]
  def wire_options(%{wires: [_, _ | _] = wires}),
    do: Enum.map(wires, &{wire_label(&1), to_string(&1)})

  def wire_options(_provider), do: []

  defp wire_label(:anthropic), do: gettext("The Anthropic Messages API")
  defp wire_label(:openai_chat), do: gettext("OpenAI chat completions")
  defp wire_label(:openai_responses), do: gettext("The OpenAI Responses API")
  defp wire_label(:google), do: gettext("The Gemini API")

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
  Adds the model `values["model_id"]` to the provider `id` of `site_id` as `actor`, and starts its
  conformance test on that model alone (`test/3`): one its plugin lists takes the plugin's name
  and prices unless `values` gives them (`name` and the `price_*` fields); one it does not list is
  added by hand. Answers the model's row; it cannot take a job until its test passes (#263).

  A model that is on and has not passed its test yet, such as one just added whose test failed, is
  tested again with what `values` give; any other the provider already has is refused. A test that
  cannot start (another one is running) answers its sentence, and the model stays added.
  """
  @spec add_model(map(), String.t() | nil, String.t(), map()) ::
          {:ok, Model.t()} | {:error, term()}
  def add_model(actor, site_id, id, values) do
    model_id = blank(values["model_id"])

    with %{row: %ModelProvider{} = row} = provider <- find(site_id, id) || {:error, :refused},
         true <- is_binary(model_id) || {:error, gettext("Type the model's id.")},
         {:ok, model} <- added(actor, site_id, provider, row, model_id, values),
         {:ok, _asked} <- test(actor, provider, [model.id]) do
      {:ok, model}
    else
      %{row: nil} -> {:error, gettext("Connect it first, then add its models.")}
      error -> error
    end
  end

  defp added(actor, site_id, provider, row, model_id, values) do
    listed = row |> listed() |> Map.get(model_id)

    params =
      %{
        provider_id: row.id,
        model_id: model_id,
        name: blank(values["name"]),
        good_at: blank(values["good_at"]),
        added_by_hand?: is_nil(listed)
      }
      |> Map.merge(prices(values))
      |> Map.reject(fn {_key, value} -> is_nil(value) end)

    case Enum.find(provider.models, &(&1.id == model_id)) do
      nil -> Model |> Scope.create(:add, params, actor, site_id) |> refusal()
      %{conformed?: false, off?: false, row: model} -> typed_again(actor, model, values)
      _listed -> {:error, gettext("This model is already listed.")}
    end
  end

  # A model added before keeps the name and the prices typed with this try: an empty price is the
  # plugin's again, an empty name changes nothing.
  defp typed_again(actor, model, values) do
    params =
      for field <- [:name | @prices],
          typed = to_string(field),
          Map.has_key?(values, typed),
          value = {field, blank(values[typed])},
          value != {:name, nil},
          into: %{},
          do: value

    model |> Scope.update(:update, params, actor) |> refusal()
  end

  @doc """
  Removes the model `model_id` of `provider` as `actor`; refused with the names of the jobs that
  use it or fall back to it and of the workflows with a step that names it, `{:error, :refused}` when the provider has none of that id.
  """
  @spec remove_model(map(), provider(), String.t()) :: :ok | {:error, term()}
  def remove_model(actor, provider, model_id) do
    case Enum.find(provider.models, &(&1.id == model_id)) do
      nil -> {:error, :refused}
      model -> model.row |> Scope.destroy(:remove, actor) |> refusal()
    end
  end

  @doc """
  Corrects the prices of the model `model_id` of `provider` as `actor` (`values`: `price_in`,
  `price_out`, `price_cache_read` and `price_cache_write`, dollars for 1M tokens; empty: the price
  its plugin lists).
  """
  @spec price_model(map(), provider(), String.t(), map()) :: {:ok, Model.t()} | {:error, term()}
  def price_model(actor, provider, model_id, values) do
    case Enum.find(provider.models, &(&1.id == model_id)) do
      nil ->
        {:error, :refused}

      model ->
        model.row
        |> Scope.update(:update, prices(values), actor)
        |> refusal()
    end
  end

  # Every price of a model as it was typed; an empty one is nil, the plugin's price.
  defp prices(values), do: Map.new(@prices, &{&1, blank(values[to_string(&1)])})

  @doc """
  Whether a price is known for `model` of `provider`, so its calls count against a budget and an
  agent's most cost: one typed on its row or its plugin's, the price list's, or none to pay on a
  server the site runs. No query.
  """
  @spec priced?(provider(), map()) :: boolean()
  def priced?(provider, model) do
    not is_nil(model.price_in) or not is_nil(model.price_out) or
      provider.needs == :address or Spend.priced?(provider.kind, model.id)
  end

  @doc "Whether the plugin of `provider` lists models of its own (a hosted provider's catalog)."
  @spec listed?(provider()) :: boolean()
  def listed?(%{row: %ModelProvider{} = row}), do: row |> listed() |> map_size() > 0
  def listed?(_provider), do: false

  @doc """
  Lists what "Add a model" offers: the models the plugin of `provider` lists that it has no row
  of yet, its current ones first, then by name, each `%{id, name, price_in, price_out, current?}`; with `q`, only those whose id or name
  holds it (any case). No query: the plugin's list is in memory.
  """
  @spec catalog(provider(), String.t() | nil) :: [map()]
  def catalog(%{row: nil}, _q), do: []

  def catalog(%{row: row, models: models}, q) do
    have = MapSet.new(models, & &1.id)
    words = q |> blank() |> then(&(&1 && String.downcase(&1)))

    row
    |> listed()
    |> Map.values()
    |> Enum.reject(&MapSet.member?(have, &1.id))
    |> Enum.filter(&holds?(&1, words))
    |> Enum.sort_by(&{not Map.get(&1, :current?, true), String.downcase(&1.name)})
    |> Enum.map(
      &%{
        id: &1.id,
        name: &1.name,
        price_in: &1[:price_in],
        price_out: &1[:price_out],
        current?: Map.get(&1, :current?, true)
      }
    )
  end

  @doc """
  `catalog/2` of the provider `slug` of `site_id`, for "Add a model"'s list
  (`MishkaAutomation.ProviderCatalogModel`): one query of the provider and its models' ids. None
  on All sites or for a provider the site does not have.
  """
  @spec catalog_of(String.t() | nil, String.t() | nil, String.t() | nil) :: [map()]
  def catalog_of(site_id, slug, q) when is_binary(site_id) and is_binary(slug) do
    ModelProvider
    |> Ash.Query.filter(slug == ^slug)
    |> Ash.Query.load(models: Ash.Query.select(Model, [:id, :model_id]))
    |> Ash.read_one(authorize?: false, tenant: site_id)
    |> case do
      {:ok, %ModelProvider{} = row} ->
        catalog(%{row: row, models: Enum.map(row.models, &%{id: &1.model_id})}, q)

      _none ->
        []
    end
  end

  def catalog_of(_site_id, _slug, _q), do: []

  defp holds?(_model, nil), do: true

  defp holds?(model, words),
    do:
      String.contains?(String.downcase(model.id), words) or
        String.contains?(String.downcase(model.name), words)

  @doc """
  Has the job `job` use the model `model_key` (a model's row id) of `site_id` with `effort` (1 to
  4, or nil for the one it has), as `actor` ("Use it for a job"): its fallback stays as it is. The judge and the writer never
  share a model: "Judge" on the writer's model, or "Writing" on the judge's, is refused with the
  reason, and nothing is saved.
  """
  @spec use_for_job(map(), String.t() | nil, String.t(), String.t(), term()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def use_for_job(actor, site_id, job, model_key, effort),
    do: use_for_jobs(actor, site_id, [job], model_key, effort)

  @doc "`use_for_job/5` for several `names` at once: all of them take the model, or none does."
  @spec use_for_jobs(map(), String.t() | nil, [String.t()], String.t(), String.t() | nil) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def use_for_jobs(actor, site_id, names, model_key, effort) do
    jobs = site_id |> list() |> then(&jobs(site_id, &1)) |> Map.new(&{&1.id, &1})

    case Enum.find_value(names, &refused_job(&1, jobs, model_key)) do
      nil ->
        typed = Map.new(names, &{&1, job_on(jobs[&1], model_key, effort)})

        with {:error, %{job: _job, sentence: sentence}} <- save_jobs(actor, site_id, typed),
             do: {:error, sentence}

      sentence ->
        {:error, sentence}
    end
  end

  defp refused_job("judge", %{"writing" => %{model: model_key}}, model_key),
    do: gettext("The job Writing uses this model. The judge must use another one.")

  defp refused_job("writing", %{"judge" => %{model: model_key}}, model_key),
    do: gettext("The judge uses this model. The writer must use another one.")

  defp refused_job(job, jobs, _model_key) when is_map_key(jobs, job), do: nil
  defp refused_job(_job, _jobs, _model_key), do: gettext("Choose a job that is installed.")

  defp job_on(job, model_key, effort) do
    %{
      "model" => model_key,
      "effort" => to_string(effort || job.effort),
      "fallback" => kept_fallback(job.fallback, model_key)
    }
  end

  # A job never falls back to its own model: one that fell back to the model it now uses stops.
  defp kept_fallback(model_key, model_key), do: "stop"
  defp kept_fallback(fallback, _model_key), do: fallback

  @doc """
  The notes under the jobs of Settings' Models and providers part, from the site's providers
  (`list/1`'s) and the numbers of its calls (`MishkaAutomation.Spend.Page.models/4`, nil while
  they are not read or not shown to this person): `title`, `ok?` (green), what it means and its
  rows, opened in a drawer. `jobs` are `jobs/2`'s, for their names.
  """
  @spec facts([provider()], map() | nil, [map()]) :: [map()]
  def facts(providers, numbers, jobs) do
    [
      conformance_fact(providers),
      cache_fact(numbers),
      %{
        title: gettext("How long a model thinks"),
        ok?: false,
        text:
          gettext(
            "The effort of a job says how long the model may think. Low is fast and cheap, max is for the hardest work."
          ),
        rows: [{gettext("Set"), gettext("For each job, in the table above")}]
      },
      %{
        title: gettext("Answers in fixed fields"),
        ok?: false,
        text:
          gettext(
            "A step that needs fields gets them as typed data from the provider, not as text that must be parsed."
          ),
        rows: [{gettext("Used by"), gettext("Every Extract, Classify and Judge step")}]
      },
      %{
        title: gettext("Many tools are searched, not listed"),
        ok?: false,
        text:
          gettext(
            "An agent step with many tools does not get the whole list. It searches for a tool by what it needs."
          ),
        rows: [
          {gettext("Starts at"), gettext(~s(20 tools, set in the plugin "MCP hub and CMS tools"))}
        ]
      },
      refusals_fact(numbers, jobs)
    ]
  end

  # The last test of every provider that is on: green only when each one passed.
  defp conformance_fact(providers) do
    tests =
      for %{on?: true, off?: false} = provider <- providers, do: {provider.name, last(provider)}

    missed = for {name, %{"outcome" => outcome}} when outcome != "passed" <- tests, do: name
    waiting = for {name, nil} <- tests, do: name
    ended = for {_name, %{"ended_at" => at}} <- tests, do: at

    %{
      title: conformance_title(ended, missed, waiting),
      ok?: ended != [] and missed == [] and waiting == [],
      text: conformance_words(),
      rows: conformance_rows(tests) ++ again()
    }
  end

  defp last(%{row: %ModelProvider{last_test: %{"ended_at" => _at} = last}}), do: last
  defp last(_provider), do: nil

  defp conformance_title([], _missed, _waiting), do: gettext("No provider was tested yet")

  defp conformance_title(_ended, [_one | _rest] = missed, _waiting),
    do: gettext("The provider test: {$names} did not pass", names: Localized.list(missed))

  defp conformance_title(_ended, [], [_one | _rest] = waiting),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{The provider test: {$names} is not tested yet}}\n* {{The provider test: {$names} are not tested yet}}",
        count: length(waiting),
        names: Localized.list(waiting)
      )

  defp conformance_title(ended, [], []),
    do: gettext("The provider test passed {$date}", date: ended |> Enum.max() |> day())

  defp conformance_rows([]),
    do: [{gettext("Last run"), gettext("Never: no provider was tested yet")}]

  defp conformance_rows(tests),
    do: Enum.map(tests, fn {name, last} -> {name, last_text(last)} end)

  defp last_text(nil), do: gettext("Not tested yet")

  # Stopped before its first model: the test's own sentence says why.
  defp last_text(%{"tested" => 0, "sentence" => why, "ended_at" => at}) when is_binary(why),
    do: gettext("{$date}: {$why}", date: day(at), why: why)

  defp last_text(%{"ended_at" => at} = last),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$date}, {$passed} of 1 model passed}}\n* {{{$date}, {$passed} of {$count} models passed}}",
        date: day(at),
        passed: last["passed"] || 0,
        count: last["tested"] || 0
      )

  defp day(at),
    do: at |> String.slice(0, 10) |> Date.from_iso8601!() |> Localized.date(:MMMd)

  defp conformance_words,
    do:
      gettext(
        "Before a model may do a job, the plugin runs a fixed set of calls against it: typed output, tool calls, a long input, a refusal."
      )

  defp again,
    do: [
      {gettext("Runs again"),
       gettext("When Test it is pressed on a provider, or a model is added")}
    ]

  defp cache_fact(%{input: input, cache_read: read}) when input > 0 do
    share = round(read * 100 / input)

    %{
      title: gettext("Prompt cache hits {$share}%", share: share),
      ok?: share > 0,
      text: cache_words(),
      rows: [
        {gettext("This week"),
         gettext("{$share}% of the input tokens came from the cache", share: share)},
        {gettext("Read from the cache"),
         gettext(".input {$count :number}\n.match $count\none {{1 token}}\n* {{{$count} tokens}}",
           count: read
         )}
      ]
    }
  end

  defp cache_fact(_numbers),
    do: %{
      title: gettext("Prompt cache hits: none yet"),
      ok?: false,
      text: cache_words(),
      rows: [{gettext("This week"), gettext("No model call read from the cache yet")}]
    }

  defp cache_words,
    do:
      gettext(
        "The start of a prompt that repeats is read from the cache of the provider. It lowers the cost and the wait."
      )

  defp refusals_fact(%{refused: refused} = numbers, jobs) when refused > 0 do
    {job, count} = Enum.max_by(numbers.refused_jobs, &elem(&1, 1), fn -> {nil, 0} end)
    name = Enum.find_value(jobs, job, &(&1.id == job && &1.name))

    %{
      title:
        gettext(
          ".input {$count :number}\n.match $count\none {{1 refusal this week, {$fell} fell back}}\n* {{{$count} refusals this week, {$fell} fell back}}",
          count: refused,
          fell: numbers.fell_back
        ),
      ok?: false,
      text: refusals_words(),
      rows: [
        {gettext("Refusals this week"),
         (count > 0 && gettext("{$count}, most on the job {$job}", count: refused, job: name)) ||
           to_string(refused)},
        {gettext("Fell back"),
         gettext(
           ".input {$count :number}\n.match $count\none {{1 call used its job's fallback}}\n* {{{$count} calls used their job's fallback}}",
           count: numbers.fell_back
         )}
      ]
    }
  end

  defp refusals_fact(_numbers, _jobs),
    do: %{
      title: gettext("No refusal this week"),
      ok?: true,
      text: refusals_words(),
      rows: [{gettext("Refusals this week"), gettext("none")}]
    }

  defp refusals_words,
    do:
      gettext(
        ~s(When a model refuses or fails, the step tries the fallback of its job once. A judge has no fallback: it stops as "unknown".)
      )

  defp refusal(:ok), do: :ok
  defp refusal({:ok, _row} = ok), do: ok
  defp refusal({:error, error}), do: {:error, sentence(error)}

  # The first error of an Ash refusal as one whole sentence, for a toast or a form: its vars
  # filled in, a phrase led by its field's name and ended with a period. A policy's refusal stays
  # itself.
  defp sentence(%Ash.Error.Forbidden{} = error), do: error

  defp sentence(%{errors: [_ | _] = errors}),
    do: Enum.find_value(errors, gettext("This was not saved."), &said/1)

  defp sentence(_error), do: gettext("This was not saved.")

  defp said(%{message: message, field: :model_id} = error) when is_binary(message) do
    message
    |> Errors.translate_error(Map.get(error, :vars))
    |> Errors.label_message(gettext("The model id"))
    |> ended()
  end

  # A length a field may not pass reads as the page's other sentences do: "Good at: at most 120
  # characters.", never "Good at length must be less than or equal to 120."
  defp said(%{message: "length must be less than or equal to %{max}", field: field} = error)
       when is_atom(field) and not is_nil(field),
       do:
         gettext("{$field}: at most {$max} characters.",
           field: label(field),
           max: (Map.get(error, :vars) || [])[:max]
         )

  defp said(%{message: "length must be greater than or equal to %{min}", field: field} = error)
       when is_atom(field) and not is_nil(field),
       do:
         gettext("{$field}: at least {$min} characters.",
           field: label(field),
           min: (Map.get(error, :vars) || [])[:min]
         )

  defp said(%{message: message} = error) when is_binary(message) do
    message
    |> Errors.field_message(Map.get(error, :vars), Map.get(error, :field), nil)
    |> ended()
  end

  defp said(_error), do: nil

  defp label(field), do: field |> to_string() |> String.replace("_", " ") |> String.capitalize()

  defp ended(said) do
    case Errors.sentence?(said) do
      true -> said
      false -> said <> "."
    end
  end
end
