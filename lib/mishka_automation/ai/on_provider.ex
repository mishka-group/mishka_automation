# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.OnProvider do
  @moduledoc """
  A call that is no chat, on one of a site's model providers (`MishkaAutomation.ModelProvider`):
  how Knowledge's `req_llm` embedder and reranker (`MishkaAutomation.Knowledge.Embedder.ReqLlm`,
  `MishkaAutomation.Knowledge.Reranker.ReqLlm`) offer a provider's models and call them.

    * `offers/2` answers the providers of the site that can embed (`:embeds`) or rerank
      (`:reranks`), each with its models (`MishkaAutomation.AI.Provider.offers/3`). One turned off,
      not connected, or with no key for work that starts by itself is left out.
    * `find/4` finds a model of the provider a space or a reranker names by its slug, with the keys
      to try, or says in a sentence what is wrong with it. A model the site also keeps as a row
      (`MishkaAutomation.Model`, added by its id) has the row's price, and is refused while that
      row is turned off.
    * `call/4` makes the call: at the provider's address, inside its requests and tokens a minute
      (`MishkaAutomation.AI.Limits`), with its headers, and with its keys in order, each only
      to the host it was typed for (`MishkaAutomation.AI.Auth.key/3`). A key the
      provider refuses, or holds over its limit, tells
      `MishkaAutomation.AI.Call.key_refused_event/0` and the next one is tried. The call runs
      inside `MishkaAutomation.AI.Auth.unlogged/2`, and nothing is tried again here: the caller's
      job is.

  Knowledge works by itself, in the background and for searches alike, so it uses the keys for
  runs that start by themselves (`MishkaAutomation.AI.Models.keys/2`).

  These calls keep no usage row and pass no budget gate, as `MishkaAutomation.AI.Call`'s do.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.AI.{Auth, Call, Limits, Models, Provider, Said}
  alias MishkaAutomation.{Model, ModelProvider, Plugins}

  @typedoc "What a call is made for: vectors, or the order of a search's hits."
  @type what :: :embeds | :reranks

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

  @doc "Lists who can do `what` on `site_id`, oldest first (see the moduledoc). Two queries."
  @spec offers(String.t(), what()) :: [offer()]
  def offers(site_id, what) when is_binary(site_id) do
    ModelProvider
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.load([:key_count, keys: [:connection_name]])
    |> Ash.read!(authorize?: false, tenant: site_id, page: false)
    |> Enum.flat_map(&offer(&1, what))
  end

  defp offer(provider, what) do
    with {:ok, _keys} <- Models.keys(provider, :itself),
         {:ok, plugin} <- Provider.fetch(provider.kind),
         %{models: models, any?: any?} when models != [] or any? <-
           Provider.offers(plugin, ModelProvider.as_map(provider), what) do
      [%{key: provider.slug, label: provider.name, models: models, any?: any?}]
    else
      _cannot -> []
    end
  end

  @doc """
  The model `id` of the provider with the slug `slug` on `site_id`, able to do `what`, or
  `{:error, sentence}` (see the moduledoc). Three queries at most.
  """
  @spec find(String.t() | nil, String.t() | nil, String.t(), what()) ::
          {:ok, found()} | {:error, String.t()}
  def find(site_id, slug, id, what)
      when is_binary(site_id) and is_binary(slug) and is_binary(id) do
    with {:ok, provider} <- provider(site_id, slug, id),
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

  def find(_site_id, _slug, _id, _what),
    do:
      {:error,
       gettext(
         "No model provider of this site is picked for it yet. Pick one, and its model, in Settings, Knowledge."
       )}

  defp provider(site_id, slug, id) do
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
           "This site has no model provider \"{$name}\" now. Pick another in Settings, Knowledge.",
           name: slug
         )}
    end
  end

  defp keys(provider) do
    with {:error, why} <- Models.keys(provider, :itself), do: {:error, Models.unusable(why)}
  end

  defp offered(plugin, provider, id, what) do
    %{models: models, any?: any?} = Provider.offers(plugin, ModelProvider.as_map(provider), what)

    case {Enum.find(models, &(&1.id == id)), any? and id != ""} do
      {%{} = model, _any} -> {:ok, model, true}
      {nil, true} -> {:ok, %{id: id, name: id, spec: Provider.embedding_spec(id)}, false}
      {nil, false} -> {:error, not_offered(provider.name, id, what)}
    end
  end

  defp not_offered(name, id, :embeds),
    do: gettext("{$name} has no model \"{$model}\" that embeds.", name: name, model: id)

  defp not_offered(name, id, :reranks),
    do: gettext("{$name} has no model \"{$model}\" that reranks.", name: name, model: id)

  # The site's own row of the model: its price counts, and a model turned off is not called.
  defp kept(_model, %{models: [%{off_at: %DateTime{}} | _rest]}),
    do: {:error, Models.unusable(:model_off)}

  defp kept(model, %{models: rows} = provider) do
    own = Enum.find_value(rows, &(&1.price_in && Decimal.to_float(&1.price_in)))
    free = if Models.free?(provider), do: 0
    {:ok, Map.put(model, :price_in, own || model[:price_in] || free)}
  end

  @doc """
  Calls the model `found` (`find/4`) on `site_id`: `fun` is handed the ReqLLM options of the call
  (its key, its address and, in `req_http_options`, no retry, its time and its headers) and answers ReqLLM's own result.
  Answers `{:ok, result}`, `{:snooze, seconds}` when the provider, or its own limit a minute, asks
  to wait, or `{:error, sentence}`.

  `opts`: `receive_timeout` (the most a call may take in milliseconds; the provider's own `timeout`
  when it is shorter), `slow_down` (seconds to wait when the provider names none), `could_not`
  (a function of a reason, the sentence of any other failure) and `req_http_options`.
  """
  @spec call(String.t(), found(), keyword(), (keyword() -> {:ok, term()} | {:error, term()})) ::
          {:ok, term()} | {:snooze, pos_integer()} | {:error, String.t()}
  def call(site_id, %{provider: provider} = found, opts, fun) do
    with {:ok, base} <- Auth.address(address(found)),
         :ok <- Limits.take(site_id, provider) do
      timeout =
        min(ModelProvider.limits(provider)["timeout"] * 1000, opts[:receive_timeout] || 30_000)

      headers = Provider.headers(found.plugin, ModelProvider.as_map(provider), %{})

      options =
        base ++
          [
            req_http_options:
              [headers: headers, max_retries: 0, receive_timeout: timeout] ++
                (opts[:req_http_options] || [])
          ]

      keyed(
        %{
          site_id: site_id,
          provider: provider,
          options: options,
          heard: [timeout: timeout] ++ Keyword.take(opts, [:slow_down, :could_not]),
          fun: fun
        },
        if(found.keys == [], do: [nil], else: found.keys)
      )
    end
  end

  @doc "Adds the `tokens` a call of `found` used to its provider's tokens this minute."
  @spec spent(String.t(), found(), non_neg_integer()) :: :ok
  def spent(site_id, %{provider: provider}, tokens), do: Limits.spent(site_id, provider, tokens)

  defp address(%{model: %{base_url: url}}) when is_binary(url), do: url
  defp address(%{provider: %{base_url: url}}) when is_binary(url), do: url
  defp address(%{plugin: plugin}), do: Plugins.values(plugin).base_url

  defp keyed(call, [name | others]) do
    case secret(call.site_id, name, call.options[:base_url]) do
      {:ok, secret} ->
        secret
        |> Auth.unlogged(fn -> call.fun.(signed(secret) ++ call.options) end)
        |> heard(call, secret)
        |> next(call, name, others)

      {:error, sentence} ->
        next({:key_refused, sentence}, call, name, others)
    end
  end

  # A server of the site needs no key: ReqLLM is told so, and sends no authorization.
  defp signed(""), do: [provider_options: [auth_mode: :none]]
  defp signed(secret), do: [api_key: secret]

  defp secret(_site_id, nil, _url), do: {:ok, ""}

  defp secret(site_id, name, url) do
    with {:ok, secret, _connection} <- Auth.key(site_id, name, url), do: {:ok, secret}
  end

  defp heard({:ok, result}, _call, _secret), do: {:ok, result}

  defp heard({:error, error}, call, secret) do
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
