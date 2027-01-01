# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.OnProvider do
  @moduledoc """
  A call that is no chat, on one of a site's model providers (`MishkaAutomation.ModelProvider`):
  how Knowledge's `req_llm` embedder and reranker (`MishkaAutomation.Knowledge.Embedder.ReqLlm`,
  `MishkaAutomation.Knowledge.Reranker.ReqLlm`) and its parser of recordings
  (`MishkaAutomation.AI.Parser.Recording`) offer a provider's models and call them.

    * `offers/2` answers the providers of the site that can embed (`:embeds`), rerank
      (`:reranks`) or write out speech (`:transcribes`), each with its models (`MishkaAutomation.AI.Provider.offers/3`). One turned off,
      not connected, or with no key for work that starts by itself is left out. One that takes any
      model for speech, as a server of the site's own, also offers the models the site has added to
      it, but those that are off or passed the test of a chat: whether one hears is not known, so
      the person decides.
    * `without/2` names the connected ones that cannot.
    * `listed/2` asks a provider that names no embedding model here for its own list.
    * `find/4` finds a model of the provider a space or a reranker names by its slug, with the keys
      to try, or says in a sentence what is wrong with it. A model the site also keeps as a row
      (`MishkaAutomation.Model`, added by its id) has the row's price, and is refused while that
      row is turned off.
    * `call/4` makes the call, on the one path every call to a provider takes
      (`MishkaAutomation.AI.Call.checked/4`): the plugins of `"automation:ai:before_call"` first,
      the budget gate with its holds and the provider's monthly cap among them; then the
      provider's address, once it was checked, inside its requests and tokens a minute
      (`MishkaAutomation.AI.Limits`),
      with its headers and its keys in order, each only to the host it was typed for
      (`MishkaAutomation.AI.Auth.key/3`); then its usage row
      (`MishkaAutomation.Spend.record/1`, of the kind `:knowledge`) and the plugins of
      `"automation:ai:after_call"`. A key the provider refuses, or holds over its limit, tells
      `MishkaAutomation.AI.Call.key_refused_event/0` and the next one is tried. The call runs
      inside `MishkaAutomation.AI.Auth.unlogged/2`, and nothing is tried again here: the caller's
      job is. A call that is stopped, by a budget, a cap or a plugin, answers `{:held, sentence}`
      and nothing is sent.

  Knowledge works by itself, in the background and for searches alike, so it uses the keys for
  runs that start by themselves (`MishkaAutomation.AI.Models.keys/2`).

  ## What the plugins read

  The same data as a model call's (`MishkaAutomation.AI.Call`), with `kind` `:embed`, `:rerank` or
  `:transcribe`, no fallback, and a request whose `messages` are the texts, one each: a batch's
  pieces, a question, or a question and then the hits a reranker orders. A plugin may change
  their words, and what it answers is what is sent; it may not add or take one away. Its `job` is
  `"knowledge.embed"`, `"knowledge.query"`, `"knowledge.rerank"` or `"knowledge.transcribe"`. A
  recording's one text is its file's name; its request also says the most `seconds` it may hold,
  and `price_minute` stands beside the model. Its bytes are not handed to a plugin.

  ## Its usage row

  The tokens the provider counted, else an estimate of the texts
  (`MishkaAutomation.Knowledge.Tokens.estimate/1`; Google counts none for embeddings), at the
  model's price in (`find/4`); a model with no known price keeps its tokens and `cost_from: :none`,
  as elsewhere. Its key is the one the caller names (a batch's, the same on every try, so a batch
  run again counts once), else the step's of a run with the texts' hash, else a fresh one.

  A recording's row keeps its `seconds` instead (the provider's, else the file's own) and costs
  them at the model's `price_minute`, else what the provider said it cost; with neither, or with no
  length known, its cost is not known.

  It costs what a model call does: the gate's four queries for a call that goes (one with no
  budget), the row's two, and one to let the hold go.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  require Logger

  alias MishkaAutomation.AI.{Auth, Call, Limits, Models, Provider, Said}
  alias MishkaAutomation.AI.Call.{Answer, Request}
  alias MishkaAutomation.AI.Hooks.KeyCheck
  alias MishkaAutomation.Knowledge.Tokens
  alias MishkaAutomation.{Model, ModelProvider, Plugins, Spend}
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomation.Spend.{Cut, GroupCap, InFlight, Subject}

  @zero Decimal.new(0)
  @who [
    :run_id,
    :step_id,
    :step_run_id,
    :workflow_id,
    :project_id,
    :bot_id,
    :team_id,
    :person_id,
    :scope,
    :visit,
    :attempt,
    :actor_id,
    :started_by_kind,
    :group_budgets
  ]

  @typedoc "What a call is made for: vectors, the order of a search's hits, or a recording's words."
  @type what :: :embeds | :reranks | :transcribes

  @typedoc "A provider of the site and the models it offers."
  @type offer :: %{
          key: String.t(),
          label: String.t(),
          models: [Provider.knowledge_model()],
          any?: boolean()
        }

  @typedoc "A model found on a provider of the site (`find/4`), for `call/4`."
  @type found :: %{
          provider: ModelProvider.t(),
          plugin: module(),
          keys: [String.t()],
          model: Provider.knowledge_model(),
          listed?: boolean()
        }

  @typedoc """
  Who and what a call is for, as `MishkaAutomation.AI.Call.Request` names it: the person
  (`:actor_id`, `:started_by_kind`), the run and its step (`:run_id`, `:step_id`, `:step_run_id`,
  `:scope`, `:visit`, `:attempt`), its workflow and project, the budgets of its groups
  (`:group_budgets`); and `:key`, its usage row's key.
  """
  @type who :: map()

  @doc """
  Lists who can do `what` on `site_id`, oldest first (see the moduledoc). Two queries, and one more
  for `:transcribes`.
  """
  @spec offers(String.t(), what()) :: [offer()]
  def offers(site_id, what) when is_binary(site_id) do
    ModelProvider
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.load([:key_count, keys: [:connection_name]] ++ added(what))
    |> Ash.read!(authorize?: false, tenant: site_id, page: false)
    |> Enum.flat_map(&offer(&1, what))
  end

  # The site's own models that may hear: on, and none that is known to chat.
  defp added(:transcribes),
    do: [
      models:
        Model
        |> Ash.Query.filter(is_nil(off_at) and is_nil(conformance_at))
        |> Ash.Query.sort(inserted_at: :asc)
    ]

  defp added(_listed), do: []

  defp offer(provider, what) do
    with {:ok, _keys} <- Models.keys(provider, :itself),
         {:ok, plugin} <- Provider.fetch(provider.kind),
         %{models: models, any?: any?} when models != [] or any? <-
           Provider.offers(plugin, ModelProvider.as_map(provider), what) do
      models = models ++ own(any? && what, provider, models)
      [%{key: provider.slug, label: provider.name, models: models, any?: any?}]
    else
      _cannot -> []
    end
  end

  defp own(:transcribes, %{models: rows}, listed) do
    for %{model_id: id, name: name} <- rows,
        not Enum.any?(listed, &(&1.id == id)),
        do: %{id: id, name: name, spec: unlisted(id, :transcribes)}
  end

  defp own(_what, _provider, _listed), do: []

  @doc """
  The connected providers of `site_id` with no model that can do `what`, oldest first:
  `t:MishkaAutomation.Knowledge.Embedder.without/0`. One that can, but has no key for work that
  starts by itself, is not among them. Two queries.
  """
  @spec without(String.t(), what()) :: [
          %{slug: String.t(), name: String.t(), address?: boolean()}
        ]
  def without(site_id, what) when is_binary(site_id) do
    for %{row: row} = provider <- Providers.connected(site_id),
        {:ok, plugin} <- [Provider.fetch(row.kind)],
        %{models: [], any?: false} <- [Provider.offers(plugin, ModelProvider.as_map(row), what)],
        do: %{slug: row.slug, name: row.name, address?: provider.needs in [:address, :both]}
  end

  @doc """
  The model `id` of the provider with the slug `slug` on `site_id`, able to do `what`, or
  `{:error, sentence}` (see the moduledoc). Three queries at most.
  """
  @spec find(String.t() | nil, String.t() | nil, String.t(), what()) ::
          {:ok, found()} | {:error, String.t()}
  def find(site_id, slug, id, what)
      when is_binary(site_id) and is_binary(slug) and is_binary(id) do
    with {:ok, provider} <- provider(site_id, slug, id, what),
         {:ok, keys} <- keys(provider),
         {:ok, plugin} <- Provider.fetch(provider.kind),
         {:ok, model, listed?} <- offered(plugin, provider, id, what),
         {:ok, model} <- kept(model, provider) do
      {:ok, %{provider: provider, plugin: plugin, keys: keys, model: model, listed?: listed?}}
    else
      {:error, sentence} ->
        {:error, sentence}

      :error ->
        {:error, gettext("No plugin answers for the provider \"{$name}\" now.", name: slug)}
    end
  end

  def find(_site_id, _slug, _id, what),
    do:
      {:error,
       gettext(
         "No model provider of this site is picked for it yet. Pick one, and its model, under \"{$part}\".",
         part: part(what)
       )}

  # Where it is picked, by the name of its part: the sentence is read on that page too.
  defp part(:embeds), do: gettext("Model for embeddings")
  defp part(:reranks), do: gettext("Reranker")
  defp part(:transcribes), do: gettext("Model for voice notes")

  defp provider(site_id, slug, id, what) do
    ModelProvider
    |> Ash.Query.filter(slug == ^slug)
    |> Ash.Query.load([
      :key_count,
      keys: [:connection_name],
      models: Ash.Query.filter(Model, model_id == ^id)
    ])
    |> Ash.read_one(authorize?: false, tenant: site_id)
    |> case do
      {:ok, %ModelProvider{} = provider} ->
        {:ok, provider}

      _none ->
        {:error,
         gettext(
           ~s(This site has no model provider "{$name}" now. Pick another under "{$part}".),
           name: slug,
           part: part(what)
         )}
    end
  end

  defp keys(provider) do
    with {:error, why} <- Models.keys(provider, :itself), do: {:error, Models.unusable(why)}
  end

  defp offered(plugin, provider, id, what) do
    row = ModelProvider.as_map(provider)
    %{models: models, any?: any?} = Provider.offers(plugin, row, what)

    case {Enum.find(models, &(&1.id == id)), any? and id != ""} do
      {%{} = model, _any} -> {:ok, at(model, row, what), true}
      {nil, true} -> {:ok, at(%{id: id, name: id, spec: unlisted(id, what)}, row, what), false}
      {nil, false} -> {:error, not_offered(provider.name, id, what)}
    end
  end

  # A provider that embeds at another address of its host is called there.
  defp at(model, row, :embeds) do
    case Provider.embeds_at(row) do
      nil -> model
      url -> Map.put_new(model, :base_url, url)
    end
  end

  defp at(model, _row, _what), do: model

  defp unlisted(id, :transcribes), do: Provider.speech_spec(id)
  defp unlisted(id, _embeds), do: Provider.embedding_spec(id)

  defp not_offered(name, id, :embeds),
    do: gettext("{$name} has no model \"{$model}\" that embeds.", name: name, model: id)

  defp not_offered(name, id, :reranks),
    do: gettext("{$name} has no model \"{$model}\" that reranks.", name: name, model: id)

  defp not_offered(name, id, :transcribes),
    do:
      gettext("{$name} has no model \"{$model}\" that writes out speech.", name: name, model: id)

  # The site's own row of the model: its price counts, and a model turned off is not called.
  defp kept(_model, %{models: [%{off_at: %DateTime{}} | _rest]}),
    do: {:error, Models.unusable(:model_off)}

  defp kept(model, %{models: rows} = provider) do
    own = Enum.find_value(rows, &(&1.price_in && Decimal.to_float(&1.price_in)))
    free = if Models.free?(provider), do: 0

    {:ok,
     Map.merge(model, %{
       price_in: own || model[:price_in] || free,
       price_minute: model[:price_minute] || free
     })}
  end

  @list_timeout 5_000

  @doc """
  The models that embed in the own list of the provider with the slug `slug` on `site_id`
  (`GET /models` where it embeds, `MishkaAutomation.AI.Provider.embedding_list/1`): one try with its
  first key, which goes only to the host it was given for, and at most 5 seconds. A person who
  picks a model asks it; nothing keeps the answer. `{:error, sentence}` when it could not be read,
  with a line in the log when the provider was asked.
  """
  @spec listed(String.t(), String.t()) ::
          {:ok, [Provider.knowledge_model()]} | {:error, String.t()}
  def listed(site_id, slug) when is_binary(site_id) and is_binary(slug) do
    with {:ok, provider} <- provider(site_id, slug, "", :embeds),
         {:ok, keys} <- keys(provider),
         {:ok, plugin} <- Provider.fetch(provider.kind),
         url = Provider.embeds_at(provider) || address(%{plugin: plugin, provider: provider}),
         {:ok, base} <- Auth.address(url),
         {:ok, secret, _connection} <- Auth.secret(site_id, List.first(keys), url) do
      row = %{ModelProvider.as_map(provider) | base_url: url, wire: :openai_chat}

      {_waited, answer} =
        Auth.timed(secret, fn -> KeyCheck.list(plugin, row, secret, base, @list_timeout) end)

      read_list(answer, provider)
    else
      {:error, sentence} -> {:error, sentence}
      :error -> {:error, not_listed(slug)}
    end
  end

  defp read_list({:ok, %{status: 200, body: body}}, _provider),
    do: {:ok, Provider.embedding_list(body)}

  defp read_list(answer, provider) do
    Logger.warning(
      "[mishka_automation] a provider's list of models was not read: provider #{provider.slug}, " <>
        "site #{provider.site_id}, #{unread(answer)}"
    )

    {:error, not_listed(provider.name)}
  end

  defp unread({:ok, %{status: status}}), do: "status #{status}"
  defp unread({:error, error}), do: Said.kind(error)
  defp unread(:unchecked), do: "no address"

  defp not_listed(name),
    do: gettext("The list of models of {$name} could not be read now.", name: name)

  @doc """
  Calls the model `found` (`find/4`) on `site_id`, as the moduledoc says: `fun` is handed the
  texts and the ReqLLM options of the call (its key, its address and, in `req_http_options`, no
  retry, its time and its headers) and answers ReqLLM's own result.

  Answers `{:ok, result, %{tokens:, cost:}}` (the cost nil when no price is known; a recording's
  `seconds:` too),
  `{:held, sentence}` when a budget, a cap or a plugin stopped it, `{:snooze, seconds}` when the
  provider, or its own limit a minute, asks to wait, or `{:error, sentence}`.

  `opts`: `kind` (`:embed`, `:rerank` or `:transcribe`), `job` and `texts` (required); `who`
  (`t:who/0`); `counted` (a function of the result that answers `%{tokens:, cost:}`, what the
  provider counted, and a recording's `seconds:`); a recording's `seconds` (its length when its file
  says it) and `most_seconds`; `receive_timeout` (the most a call may take in milliseconds; the provider's
  own `timeout` when it is shorter), `slow_down` (seconds to wait when the provider names none),
  `could_not` (a function of a reason, the sentence of any other failure) and `req_http_options`.
  """
  @spec call(
          String.t(),
          found(),
          keyword(),
          ([String.t()], keyword() -> {:ok, term()} | {:error, term()})
        ) ::
          {:ok, term(),
           %{
             required(:tokens) => non_neg_integer(),
             required(:cost) => number() | nil,
             optional(:seconds) => pos_integer() | nil
           }}
          | {:held, String.t()}
          | {:snooze, pos_integer()}
          | {:error, String.t()}
  def call(site_id, found, opts, fun) do
    result = made(site_id, found, opts, fun)
    InFlight.release()
    result
  end

  defp made(site_id, found, opts, fun) do
    with {:ok, asked} <- request(site_id, opts),
         {:ok, texts, request} <- checked(opts[:kind], asked, found),
         {:ok, result} <-
           Cut.watched(cut(found, request, opts), fn ->
             sent(site_id, found, opts, &fun.(texts, &1))
           end) do
      usage = result |> used(texts, found, opts) |> recorded(found, request, opts)
      Call.read({:ok, answer(found, usage)}, request)
      {:ok, result, Map.take(usage, [:tokens, :cost, :seconds])}
    end
  end

  ## Before it is sent

  defp request(site_id, opts) do
    who = opts[:who] || %{}

    who
    |> counted(site_id)
    |> Map.take(@who)
    |> Map.merge(%{
      site_id: site_id,
      job: opts[:job],
      messages: Enum.map(opts[:texts], &%{role: "user", content: &1}),
      seconds: opts[:most_seconds],
      attended?: false
    })
    |> Request.builder()
    |> case do
      {:ok, request} -> {:ok, request}
      {:error, _errors} -> {:error, gettext("These texts cannot be sent to a provider.")}
    end
  end

  defp counted(%{project_id: _known} = who, _site_id), do: who

  defp counted(who, site_id),
    do: site_id |> Subject.of(who[:workflow_id]) |> Map.merge(who)

  defp checked(kind, asked, %{provider: provider, model: model}) do
    chosen = %{
      provider: provider,
      model: row(model),
      effort: nil,
      price_minute: price(model[:price_minute])
    }

    case Call.checked(kind, asked, chosen, nil) do
      {:ok, %{messages: messages} = request, _data} -> kept_all(messages, asked, request)
      {:held, %{said: sentence}} -> {:held, sentence}
      {:error, sentence} -> {:held, sentence}
    end
  end

  defp kept_all(messages, %{messages: asked}, request) do
    case length(messages) == length(asked) do
      true -> {:ok, Enum.map(messages, & &1.content), request}
      false -> {:held, gettext("Held: a plugin changed how many texts are sent.")}
    end
  end

  # The model as the plugins read one: its id, and its price in alone, since a vector or an order
  # is not billed by its tokens out.
  defp row(%{id: id, name: name} = model),
    do:
      struct(Model, model_id: id, name: name, price_in: price(model[:price_in]), price_out: @zero)

  defp price(nil), do: nil
  defp price(price) when is_float(price), do: Decimal.from_float(price)
  defp price(price), do: Decimal.new(price)

  ## What it used

  # What the provider counted, else an estimate of the texts; priced by the model's own price.
  defp used(result, texts, %{model: model}, opts) do
    said = if opts[:counted], do: opts[:counted].(result), else: %{}

    if opts[:kind] == :transcribe,
      do: heard_for(said, model, opts),
      else: read(said, texts, model)
  end

  defp heard_for(said, model, opts) do
    seconds = said[:seconds] || opts[:seconds]

    {cost, from} =
      case {seconds, model[:price_minute], said[:cost]} do
        {seconds, price, _said} when is_integer(seconds) and is_number(price) ->
          {Float.round(seconds * price / 60, 8), :price_list}

        {_seconds, _price, said} when is_number(said) ->
          {said, :provider}

        _unknown ->
          {nil, :none}
      end

    %{tokens: said[:tokens] || 0, seconds: seconds, cost: cost, cost_from: from}
  end

  defp read(said, texts, model) do
    tokens =
      case said[:tokens] do
        tokens when is_integer(tokens) and tokens > 0 -> tokens
        _uncounted -> Enum.sum_by(texts, &Tokens.estimate/1)
      end

    %{tokens: tokens, cost: cost(tokens, model[:price_in], said[:cost])}
  end

  defp cost(tokens, price, _said) when is_number(price), do: tokens * price / 1_000_000
  defp cost(_tokens, _none, said) when is_number(said), do: said
  defp cost(_tokens, _none, _said), do: nil

  defp recorded(
         %{tokens: tokens} = usage,
         %{provider: provider} = found,
         request,
         opts
       ) do
    Limits.spent(request.site_id, provider, tokens)

    %{
      site_id: request.site_id,
      key: key(opts[:who][:key], request, opts),
      kind: :knowledge,
      run_id: request.run_id,
      step_run_id: request.step_run_id,
      workflow_id: request.workflow_id,
      project_id: request.project_id,
      bot_id: request.bot_id,
      team_id: request.team_id,
      person_id: Subject.person(request),
      groups: GroupCap.keys(request.group_budgets),
      started_by_id: request.actor_id,
      started_by_kind: request.started_by_kind,
      provider: provider.kind,
      provider_id: provider.id,
      model: found.model.id,
      job: request.job,
      tokens_in: tokens,
      seconds: usage[:seconds],
      cut: Map.get(usage, :cut, false) and not Models.free?(provider)
    }
    |> Map.merge(priced(usage))
    |> Spend.record()
    |> case do
      {:ok, %{cost: cost, cost_from: from}} ->
        Map.merge(usage, %{cost: Spend.known(cost, from), cost_from: from})

      {:ok, :duplicate} ->
        usage

      {:error, _error} ->
        Logger.warning(
          "A Knowledge call's usage row was not kept: site #{request.site_id}, model #{found.model.id}, #{opts[:kind]}"
        )

        usage
    end
  end

  # Keeps the row of a call whose process was ended in it: these providers report what a call used
  # only with its answer, so nothing of it is known.
  defp cut(found, request, opts) do
    request = %{request | messages: []}
    opts = Keyword.take(opts, [:kind, :who, :texts])
    key = key(opts[:who][:key], request, opts) <> Cut.new_suffix()
    who = [kind: opts[:kind], who: %{key: key}]

    fn _nothing_reported ->
      recorded(%{tokens: 0, cost: nil, cost_from: :none, cut: true}, found, request, who)
    end
  end

  defp priced(%{cost_from: from, cost: cost}), do: %{cost: cost || 0, cost_from: from}
  defp priced(%{cost: nil}), do: %{}
  defp priced(%{cost: cost}), do: %{cost: cost, cost_from: :price_list}

  defp key(key, _request, _opts) when is_binary(key), do: key

  defp key(_none, %{run_id: run_id, step_id: step_id} = request, opts)
       when is_binary(run_id) and is_binary(step_id) do
    scope = request.scope || run_id
    call = Spend.key(scope, step_id, request.visit, request.attempt, request.turn, 0)
    Enum.join([call, opts[:kind], Spend.digest(opts[:texts])], ":")
  end

  defp key(_none, _request, opts), do: "#{opts[:kind]}:#{Ecto.UUID.generate()}"

  defp answer(%{model: model, provider: provider}, usage) do
    {:ok, answer} =
      Answer.builder(%{
        usage: %{
          tokens_in: usage.tokens,
          tokens_out: 0,
          cache_read: 0,
          cache_write: 0,
          reasoning: 0,
          cost: usage.cost,
          cost_from: usage[:cost_from] || :none
        },
        model: model.id,
        provider: provider.slug
      })

    answer
  end

  ## The call

  defp sent(site_id, %{provider: provider} = found, opts, fun) do
    with {:ok, base} <- Auth.address(address(found)),
         :ok <- Limits.take(site_id, provider) do
      timeout =
        min(ModelProvider.limits(provider)["timeout"] * 1000, opts[:receive_timeout] || 30_000)

      headers = Provider.headers(found.plugin, ModelProvider.as_map(provider), %{})

      http =
        [headers: headers, max_retries: 0, receive_timeout: timeout] ++
          (opts[:req_http_options] || [])

      keyed(
        %{
          site_id: site_id,
          provider: provider,
          model: found.model.id,
          options: Auth.options(base, http),
          heard: [timeout: timeout] ++ Keyword.take(opts, [:slow_down, :could_not]),
          fun: fun
        },
        if(found.keys == [], do: [nil], else: found.keys)
      )
    end
  end

  defp address(%{model: %{base_url: url}}) when is_binary(url), do: url
  defp address(%{provider: %{base_url: url}}) when is_binary(url), do: url
  defp address(%{plugin: plugin}), do: Plugins.values(plugin).base_url

  defp keyed(call, [name | others]) do
    case Auth.secret(call.site_id, name, call.options[:base_url]) do
      {:ok, secret, connection} ->
        {waited, result} =
          Auth.timed(secret, fn -> call.fun.(signed(secret) ++ call.options) end)

        result
        |> heard(%{call | heard: [waited: waited] ++ call.heard}, secret)
        |> tap(&Auth.noted(connection, &1))
        |> next(call, name, others)

      {:error, sentence} ->
        next({:key_refused, sentence}, call, name, others)
    end
  end

  # A server of the site needs no key: ReqLLM is told so, and sends no authorization.
  defp signed(""), do: [provider_options: [auth_mode: :none]]
  defp signed(secret), do: [api_key: secret]

  defp heard({:ok, result}, _call, _secret), do: {:ok, result}

  defp heard({:error, error}, call, secret) do
    Said.warn(error, %{
      provider: call.provider.slug,
      model: call.model,
      site_id: call.site_id
    })

    case {Said.heard(error, [secret: secret] ++ call.heard), error} do
      {{:snooze, seconds}, %{status: 429}} -> {:over_limit, seconds}
      {heard, _error} -> heard
    end
  end

  defp next({:key_refused, sentence}, call, name, others) do
    key_refused(call, name, :refused)
    if others == [], do: {:error, sentence}, else: keyed(call, others)
  end

  defp next({:over_limit, seconds}, call, name, others) do
    key_refused(call, name, :limit)
    if others == [], do: {:snooze, seconds}, else: keyed(call, others)
  end

  defp next(answer, _call, _name, _others), do: answer

  defp key_refused(call, name, why),
    do:
      :telemetry.execute(Call.key_refused_event(), %{count: 1}, %{
        site_id: call.site_id,
        provider: call.provider.slug,
        key: name,
        why: why
      })
end
