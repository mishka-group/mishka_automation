# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Provider do
  @moduledoc """
  A kind of model provider (`docs/ai.md`): who answers an AI step, on which wire, and with which
  models. A site's provider is a row (`MishkaAutomation.ModelProvider`) whose `kind` is the key of
  one of these; its key is a connection (`MishkaAutomation.ModelProviderKey`). The core's are
  `anthropic`, `openai`, `google`, `local` (Ollama, LM Studio, vLLM) and `openai_compatible` (any
  address that speaks the OpenAI chat-completions wire or the Anthropic Messages wire). An
  extension adds its own on `"automation:models"` (`MishkaAutomation.Plugins`, kind
  `:model_providers`):

      defmodule MyExtension.AI.Gateway do
        use MishkaAutomation.AI.Provider,
          key: "my_extension.gateway",
          label: "Our gateway",
          summary: "Every model our gateway serves, with one key.",
          wire: :openai_chat,
          needs: :key,
          base_url: "https://gateway.example.com/v1"

        @impl true
        def models(_provider), do: [%{id: "small", name: "Small", price_in: 0.1, price_out: 0.4}]

        @impl true
        def spec(_provider, id), do: MishkaAutomation.AI.Provider.chat_spec(id)

        @impl true
        def abilities(_id), do: %{tools: true, typed_output: true}
      end

  What a kind declares:

    * `wire`: what its address speaks, `:anthropic` (Messages), `:openai_chat` (chat
      completions), `:openai_responses` (OpenAI's Responses API) or `:google` (Gemini); `wires` the
      others a row of it may pick instead (the OpenAI-compatible kind takes `:anthropic` too);
    * `needs`: `:key`, `:address` or `:both`, what a row needs before it is connected;
    * `base_url`: its own address, or nil when the row must give one;
    * `tone`: the tone of its tile on the Settings page (`:l`, `:g`, `:b`, `:a`, `:r` or `:n`);
    * `limits`: its own defaults of a provider's limits (`rpm: 50, tpm: 30_000`, say: what the
      provider allows a new account), each left out Automation's. A site changes them on the
      Provider page's Limits tab.

  And its callbacks, each handed the provider row as a plain map (`kind`, `base_url`, `wire`,
  `headers`, `session_header`, `embeds_url`):

    * `models/1` the models it offers, read from `llm_db` (`catalog/1`) for a hosted provider, none
      for one whose models are added by hand. Each is a `t:model/0`.
    * `spec/2` the ReqLLM model for one id (`t:ReqLLM.model_input/0`): a catalog string such as
      `"anthropic:claude-opus-5-5"`, or a map for an address ReqLLM does not know.
    * `headers/2` (optional) the extra headers of one call. The row's own headers, its session
      header and a user agent are added for every provider by `headers/3` here.
    * `abilities/1` what a model can do, a `t:abilities/0`; an ability it leaves out is false.
    * `server_fallback/1` (optional) the models the provider itself may ask, inside the same call,
      when the model refuses. A model with any is sent Anthropic's `fallbacks: "default"`
      (`MishkaAutomation.AI.Call.Wire`), and the budget gate counts the dearest of them too.

  No model is called here: the call is `MishkaAutomation.AI.Call`'s (#256). The test kit is
  `MishkaAutomation.Test.AIProviderCase`.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  alias MishkaAutomation.Connection.Address
  alias MishkaAutomation.ModelProvider
  alias MishkaAutomation.Spend.Prices
  alias ReqLLM.ModelHelpers

  @typedoc "What a model can do. A missing ability is false."
  @type abilities :: %{
          optional(:tools) => boolean(),
          optional(:typed_output) => boolean(),
          optional(:thinking) => boolean(),
          optional(:prompt_cache) => boolean(),
          optional(:tool_search) => boolean(),
          optional(:pictures) => boolean(),
          optional(:refusal_probe) => boolean()
        }

  @typedoc """
  A model a provider offers: its id, its name, its prices in dollars for a million tokens in and
  out, cached tokens read and tokens written to the cache (nil when not known), its context window in tokens (nil when not known), its abilities and
  what it is good at in a few words, shown beside its id (`good_at`, none when left out) and
  whether it is one of the provider's current models (`current?`, true when left out): a
  provider's first key adds only its current models, and the rest wait in "Add a model".
  """
  @type model :: %{
          required(:id) => String.t(),
          required(:name) => String.t(),
          optional(:price_in) => number() | nil,
          optional(:price_out) => number() | nil,
          optional(:price_cache_read) => number() | nil,
          optional(:price_cache_write) => number() | nil,
          optional(:context) => pos_integer() | nil,
          optional(:abilities) => abilities(),
          optional(:good_at) => String.t(),
          optional(:current?) => boolean()
        }

  @typedoc """
  A model a provider embeds, reranks or writes out speech with (`c:embeds/1`, `c:reranks/1`,
  `c:transcribes/1`), for Knowledge: its id at the provider and its name, `spec` (its ReqLLM model), the size of its vectors (`dimensions`, nil
  when not known: its first answer decides), its price in dollars for a million tokens (nil when
  not known), its context window in tokens, and `base_url` when the call goes to another address
  than the provider's. A model that writes out speech (`c:transcribes/1`) is billed by the minute:
  `price_minute` is its price in dollars for one minute (nil when not known), and `max_bytes` the
  largest recording it takes.
  """
  @type knowledge_model :: %{
          required(:id) => String.t(),
          required(:name) => String.t(),
          required(:spec) => ReqLLM.model_input(),
          optional(:dimensions) => pos_integer() | nil,
          optional(:price_in) => number() | nil,
          optional(:context) => pos_integer() | nil,
          optional(:base_url) => String.t(),
          optional(:price_minute) => number() | nil,
          optional(:max_bytes) => pos_integer()
        }

  @abilities [:tools, :typed_output, :thinking, :prompt_cache, :tool_search, :pictures]
  @hosts {__MODULE__, :hosts}

  guardedstruct do
    field :wire, atom(),
      enforce: true,
      derives: "validate(enum=Atom[anthropic::openai_chat::openai_responses::google])",
      doc: "What its address speaks."

    field :wires, list(atom()),
      default: [],
      derives: "validate(list)",
      doc: "The other wires a row of it may pick instead of `wire`."

    field :needs, atom(),
      enforce: true,
      derives: "validate(enum=Atom[key::address::both])",
      doc: "What a row needs before it is connected: a key, an address, or both."

    field :base_url, String.t(),
      derives: "validate(optional=[string, max_len=2048])",
      doc: "Its own address; nil when every row gives its own."

    field :tone, atom(),
      default: :n,
      derives: "validate(enum=Atom[l::g::b::a::r::n])",
      doc: "The design tone of its tile on the Settings page."

    field :limits, map(),
      default: %{},
      derives: "validate(map)",
      doc:
        "Its own defaults of a provider's limits (`rpm`, `tpm`, `cap`, `at_cap`, `timeout`, `tries`), each left out Automation's (`MishkaAutomation.ModelProvider.defaults/1`)."

    callback :models, [provider :: map()], [model()],
      doc: "The models it offers for the provider row `provider`."

    callback :spec, [provider :: map(), id :: String.t()], ReqLLM.model_input(),
      doc: "The ReqLLM model of the model `id` on the provider row `provider`."

    callback :headers, [provider :: map(), call :: map()], [{String.t(), String.t()}],
      optional: true,
      doc: "The extra headers of one call, besides the row's own (`headers/3`)."

    callback :abilities, [id :: String.t()], abilities(), doc: "What the model `id` can do."

    callback :server_fallback, [id :: String.t()], [String.t()],
      optional: true,
      doc: "The models the provider itself may ask when the model `id` refuses (Messages wire)."

    callback :embeds, [provider :: map()], [knowledge_model()] | {:any, [knowledge_model()]},
      optional: true,
      doc:
        "The models the row embeds with; `{:any, listed}` when a model it does not list may embed too, by its id. Left out: it does not embed."

    callback :embeds_at, [provider :: map()], String.t() | nil,
      optional: true,
      doc:
        "Where a row of this kind embeds when that is known and not its own address (`embeds_at/1`), for the key window to say so."

    callback :reranks, [provider :: map()], [knowledge_model()],
      optional: true,
      doc: "The models the row reranks with. Left out: it does not rerank."

    callback :transcribes,
             [provider :: map()],
             [knowledge_model()] | {:any, [knowledge_model()]},
             optional: true,
             doc:
               "The models the row writes out speech with; `{:any, listed}` as for `embeds/1`. Left out: it writes out none."
  end

  @doc "Every ability a model may have, in the order a page shows them."
  @spec ability_names() :: [atom()]
  def ability_names, do: @abilities

  @doc "The provider kind of `key`, when it is installed."
  @spec fetch(String.t() | nil) :: {:ok, module()} | :error
  def fetch(key), do: MishkaAutomation.Plugins.fetch(:model_providers, key)

  @doc """
  `ReqLLM.model/1` for a look at a model, with no warning for a `"provider:id"` the catalog does
  not know: it is handed to ReqLLM as an inline model.
  """
  @spec look(ReqLLM.model_input()) :: {:ok, LLMDB.Model.t()} | {:error, term()}
  def look(spec) when is_binary(spec) do
    with [name, id] <- String.split(spec, ":", parts: 2),
         {:error, _unknown} <- LLMDB.model(spec),
         provider when is_atom(provider) and not is_nil(provider) <-
           Enum.find(ReqLLM.Providers.list(), &(Atom.to_string(&1) == name)) do
      ReqLLM.model(%{provider: provider, id: id})
    else
      _known_or_unreadable -> ReqLLM.model(spec)
    end
  end

  def look(spec), do: ReqLLM.model(spec)

  @doc "The wires a row of `module` may pick: its own first, then the others it takes."
  @spec wires(module()) :: [atom()]
  def wires(module) do
    %{wire: wire, wires: wires} = MishkaAutomation.Plugins.values(module)
    Enum.uniq([wire | wires])
  end

  @doc """
  `abilities` with every ability named: what `abilities/1` of a provider left out is false, and a
  value that is not a boolean is false too.
  """
  @spec abilities(map()) :: %{atom() => boolean()}
  def abilities(abilities) when is_map(abilities),
    do: Map.new(@abilities, &{&1, Map.get(abilities, &1) == true})

  def abilities(_abilities), do: abilities(%{})

  @doc """
  What the model `id` of the provider row `provider` can do: what the row's plugin `module`
  answers (`abilities/1` of the plugin), every ability of `ability_names/0` named, and any other
  it answers (a check's own, `refusal_probe`) kept. A row whose plugin does not say whether the
  model thinks or reads pictures (models added by hand) has it from `llm_db`: it reads pictures when
  they are among what the model takes in there, and thinks when `llm_db` lists the model as one whose thinking
  is set by effort at the provider of the row's address: the one at the same host whose address
  shares the most of the row's path (OpenCode Go's `https://opencode.ai/inference/go/openai/v1`,
  for both of its wires), as OpenCode Go's `deepseek-v4.1-flash` is. Its calls then send the
  effort, with room for the thinking above the answer (`most_tokens/4`). On the Messages wire a
  model that thinks also gets `thinking_budget`: true when ReqLLM sends it a budget of tokens for
  the effort, false when it thinks adaptively. `MishkaAutomation.AI.Call`, its budget gate and
  "Test it" (`MishkaAutomation.AI.Conformance`) all read a model's abilities here.
  """
  @spec model_abilities(module(), map(), String.t()) :: %{atom() => boolean()}
  def model_abilities(module, provider, id) do
    own = id |> module.abilities() |> catalog_says(provider, id)

    own
    |> Map.merge(abilities(own))
    |> thinking_budget(module, provider, id)
  end

  defp thinking_budget(%{thinking: true} = own, module, %{wire: :anthropic} = provider, id) do
    case provider |> module.spec(id) |> look() do
      {:ok, model} ->
        Map.put(own, :thinking_budget, not ModelHelpers.adaptive_thinking_required?(model))

      {:error, _unknown} ->
        own
    end
  end

  defp thinking_budget(own, _module, _provider, _id), do: own

  # What the row's plugin says of the model stands; the catalog fills in the rest.
  defp catalog_says(%{thinking: _said, pictures: _said_too} = own, _provider, _id), do: own

  defp catalog_says(own, %{base_url: url}, id) when is_binary(url) do
    case listed_at(url) do
      nil ->
        own

      catalog ->
        found = LLMDB.model(catalog, id)
        Map.merge(%{thinking: thinks?(found), pictures: pictures?(found)}, own)
    end
  end

  defp catalog_says(own, _provider, _id), do: own

  defp pictures?({:ok, found}), do: takes_pictures?(found)
  defp pictures?(_unknown), do: false

  defp takes_pictures?(%{modalities: %{input: [_one | _more] = taken}}), do: :image in taken
  defp takes_pictures?(_model), do: false

  @doc """
  Whether the model row `model` reads pictures at the provider row `provider`
  (`model_abilities/3`): the ones a step that looks at a picture may ask.
  """
  @spec reads_pictures?(map(), map()) :: boolean()
  def reads_pictures?(provider, model) do
    case fetch(provider.kind) do
      {:ok, module} ->
        model_abilities(module, ModelProvider.as_map(provider), model.model_id).pictures

      :error ->
        false
    end
  end

  # The provider `llm_db` lists at the same host whose address shares the most of the row's path:
  # OpenCode Go's Anthropic wire (`/inference/go/anthropic`) is the provider listed at its OpenAI
  # wire (`/inference/go/openai/v1`), not OpenCode Zen (`/zen/v1`).
  defp at_uri(%URI{host: host, path: path}) when is_binary(host) do
    hosts()
    |> Map.get(host, [])
    |> Enum.map(fn {at, id} -> {shared(path, at), id} end)
    |> Enum.max_by(&elem(&1, 0), fn -> {0, nil} end)
    |> elem(1)
  end

  defp at_uri(_uri), do: nil

  # The addresses of the catalog by host, as `{path, provider}`. Every model call asks for its row's, and the
  # catalog unpacks each of its few hundred providers to answer, so they are kept for the catalog's revision.
  defp hosts do
    %{snapshot_id: revision} = LLMDB.loaded_catalog_revision()

    case :persistent_term.get(@hosts, nil) do
      {^revision, hosts} ->
        hosts

      _none_or_older ->
        hosts = read_hosts()
        :persistent_term.put(@hosts, {revision, hosts})
        hosts
    end
  end

  defp read_hosts do
    for %{id: id, base_url: listed} when is_binary(listed) <- LLMDB.providers(),
        %URI{host: host, path: path} when is_binary(host) <- [URI.parse(listed)],
        reduce: %{} do
      hosts -> Map.update(hosts, host, [{path, id}], &(&1 ++ [{path, id}]))
    end
  end

  defp shared(path, at) do
    [path, at]
    |> Enum.map(&String.split(&1 || "", "/", trim: true))
    |> Enum.zip()
    |> Enum.reduce_while(0, fn
      {same, same}, count -> {:cont, count + 1}
      _differ, count -> {:halt, count}
    end)
  end

  defp thinks?({:ok, %{capabilities: %{reasoning: %{effort: %{supported: true}}}}}), do: true

  defp thinks?({:ok, %{capabilities: %{reasoning: %{enabled: true}}, extra: %{} = extra}}),
    do: Enum.any?(extra["reasoning_options"] || [], &(&1["type"] == "effort"))

  defp thinks?(_found), do: false

  @doc """
  Which models may answer in place of the model `id` when it refuses, asked by the provider
  itself (`c:server_fallback/1` of `module`); none when `module` does not say.
  """
  @spec server_fallback(module(), String.t()) :: [String.t()]
  def server_fallback(module, id) do
    case Code.ensure_loaded?(module) and function_exported?(module, :server_fallback, 1) do
      true -> module.server_fallback(id)
      false -> []
    end
  end

  @doc """
  What the provider row `provider` of the kind `module` offers Knowledge (`what`: `:embeds`,
  `:reranks` or `:transcribes`): `%{models: [knowledge_model], any?: boolean}`, no model when the kind does not say.
  `any?` says a model it does not list may be named by its id.
  """
  @spec offers(module(), map(), :embeds | :reranks | :transcribes) :: %{
          models: [knowledge_model()],
          any?: boolean()
        }
  def offers(module, provider, what) when what in [:embeds, :reranks, :transcribes] do
    case Code.ensure_loaded?(module) and function_exported?(module, what, 1) and
           apply(module, what, [provider]) do
      false -> %{models: [], any?: false}
      {:any, models} -> %{models: models, any?: true}
      models -> %{models: models, any?: false}
    end
  end

  @doc """
  The models of the ReqLLM provider `provider` that embed, from `llm_db`, sorted by id, each with
  its size and its price; `spec` answers a model's ReqLLM model from its id. No retired or
  deprecated one.
  """
  @spec embedding_catalog(atom(), (String.t() -> ReqLLM.model_input())) :: [knowledge_model()]
  def embedding_catalog(provider, spec) when is_atom(provider) and is_function(spec, 1),
    do: provider |> listed() |> Enum.filter(&embeds?/1) |> knowledge_models(spec)

  @doc "The models of the ReqLLM provider `provider` that rerank, as `embedding_catalog/2` answers."
  @spec rerank_catalog(atom(), (String.t() -> ReqLLM.model_input())) :: [knowledge_model()]
  def rerank_catalog(provider, spec) when is_atom(provider) and is_function(spec, 1),
    do: provider |> listed() |> Enum.filter(&reranks?/1) |> knowledge_models(spec)

  @most_recorded 25_000_000

  @doc """
  The models of the ReqLLM provider `provider` that write out a recorded file, as
  `embedding_catalog/2` answers, each with the largest file it takes (25 MB, OpenAI's and Groq's).
  One that only listens live is left out. `llm_db` says no price for a minute of speech: OpenAI's
  models have none, and Groq's is a number with no unit (its page says it is for an hour), so
  `price_minute` is not known and the site types it.
  """
  @spec speech_catalog(atom(), (String.t() -> ReqLLM.model_input())) :: [knowledge_model()]
  def speech_catalog(provider, spec) when is_atom(provider) and is_function(spec, 1) do
    provider
    |> listed()
    |> Enum.filter(&transcribes?/1)
    |> knowledge_models(spec)
    |> Enum.map(&Map.merge(&1, %{price_in: nil, max_bytes: @most_recorded}))
  end

  defp transcribes?(%{retired: true}), do: false
  defp transcribes?(%{deprecated: true}), do: false

  defp transcribes?(%{id: id} = model),
    do:
      ReqLLM.ModelOperation.supported?(model, :transcription) and
        not String.contains?(id, ["live", "realtime", "stream"])

  @doc """
  The ReqLLM model of `id` written out with on the OpenAI wire (`POST /audio/transcriptions`),
  given as a map as `embedding_spec/1` is. The address is the call's `base_url`.
  """
  @spec speech_spec(String.t()) :: map()
  def speech_spec(id) when is_binary(id),
    do: %{provider: :openai, id: id, modalities: %{input: [:audio], output: [:text]}}

  defp knowledge_models(found, spec) do
    found
    |> Enum.map(fn model ->
      embeddings = is_map(model.capabilities) && model.capabilities[:embeddings]

      %{
        id: model.id,
        name: model.name || model.id,
        spec: spec.(model.id),
        dimensions: if(is_map(embeddings), do: embeddings[:default_dimensions]),
        price_in: model.cost && model.cost[:input],
        context: model.limits && model.limits[:context]
      }
    end)
    |> Enum.sort_by(& &1.id)
  end

  defp embeds?(%{retired: true}), do: false
  defp embeds?(%{deprecated: true}), do: false

  defp embeds?(%{capabilities: %{embeddings: embeddings}}),
    do: embeddings == true or is_map(embeddings)

  defp embeds?(_model), do: false

  defp reranks?(%{retired: true}), do: false
  defp reranks?(%{deprecated: true}), do: false
  defp reranks?(%{provider: :cohere, id: id}), do: String.contains?(id, "rerank")
  defp reranks?(%{capabilities: %{rerank: rerank}}), do: rerank == true or is_map(rerank)
  defp reranks?(_model), do: false

  @doc """
  The ReqLLM model of `id` embedded with on the OpenAI wire (`POST /embeddings`), given as a map
  so a model the catalog does not know is sent as it is. The address is the call's `base_url`.
  """
  @spec embedding_spec(String.t()) :: map()
  def embedding_spec(id) when is_binary(id),
    do: %{provider: :openai, id: id, capabilities: %{embeddings: true}}

  @doc "The provider `llm_db` lists at the address `url` (the same host, the closest path), or nil."
  @spec listed_at(String.t() | nil) :: atom() | nil
  def listed_at(url) when is_binary(url), do: url |> URI.parse() |> at_uri()
  def listed_at(_none), do: nil

  @doc """
  Where the provider row `provider` embeds when that is not its own address: the address typed for
  it (`embeds_url`); else, for a row on the Anthropic wire, which has no embeddings, the OpenAI
  address `llm_db` lists for the same service at the same host. Nil: at its own address.

      iex> MishkaAutomation.AI.Provider.embeds_at(%{wire: :anthropic, base_url: "https://opencode.ai/inference/go/anthropic"})
      "https://opencode.ai/inference/go/openai/v1"
      iex> MishkaAutomation.AI.Provider.embeds_at(%{wire: :openai_chat, base_url: "https://opencode.ai/inference/go/openai/v1"})
      nil
      iex> MishkaAutomation.AI.Provider.embeds_at(%{wire: :anthropic, base_url: "https://models.example/anthropic"})
      nil
  """
  @spec embeds_at(map()) :: String.t() | nil
  def embeds_at(%{embeds_url: url}) when is_binary(url), do: url

  def embeds_at(%{wire: :anthropic, base_url: base}) when is_binary(base) do
    with id when not is_nil(id) <- listed_at(base),
         {:ok, %{base_url: url}} when is_binary(url) <- LLMDB.provider(id),
         true <- openai?(url) and Address.same_host?(base, url) do
      url
    else
      _none -> nil
    end
  end

  def embeds_at(_provider), do: nil

  # What `llm_db` lists at an Anthropic address speaks that wire, which embeds nothing.
  defp openai?(url) do
    %URI{host: host, path: path} = URI.parse(url)
    not String.contains?("#{host}#{path}", "anthropic")
  end

  @doc """
  The models that embed among what a provider answered to `GET /models` (the OpenAI wire's list),
  at most 200: the ones it says embed (`type`), or, when it says no type, the ones named so
  (`nomic-embed-text`). Each with its name, its context and price in when the list says them, and
  the size of its vectors when `llm_db` knows a model of that name anywhere.
  """
  @spec embedding_list(term()) :: [knowledge_model()]
  def embedding_list(%{"data" => listed}) when is_list(listed) do
    sizes = embedding_sizes()

    listed
    |> Enum.filter(&(is_map(&1) and embedding?(&1)))
    |> Enum.take(200)
    |> Enum.map(fn %{"id" => id} = model ->
      %{
        id: id,
        name: named(model["name"], id),
        spec: embedding_spec(id),
        dimensions: sizes[bare(id)],
        price_in: number(model, ["cost", "text", "input", "price"], &(&1 >= 0 and &1 <= 10_000)),
        context: number(model, ["limit", "context"], &(is_integer(&1) and &1 in 1..100_000_000))
      }
    end)
  end

  def embedding_list(_no_list), do: []

  # The sizes `llm_db` names, by the model's id without its maker (`qwen/qwen3-embedding-8b`): the
  # size is the model's own, at whichever provider.
  defp embedding_sizes do
    for %{id: provider} <- LLMDB.providers(),
        %{id: id, capabilities: %{embeddings: %{default_dimensions: size}}} when is_integer(size) <-
          LLMDB.models(provider),
        into: %{},
        do: {bare(id), size}
  end

  defp bare(id), do: id |> String.split("/") |> List.last() |> String.downcase()

  defp embedding?(%{"id" => id} = model) when is_binary(id) and byte_size(id) in 1..200 do
    case model["type"] do
      type when is_binary(type) -> String.starts_with?(type, "embedding")
      _unsaid -> id |> String.downcase() |> String.contains?("embed")
    end
  end

  defp embedding?(_model), do: false

  defp named(name, _id) when is_binary(name) and byte_size(name) in 1..200, do: name
  defp named(_name, id), do: id

  # A number of a list from outside, wherever its maps stop.
  defp number(model, path, number?) do
    found =
      Enum.reduce_while(path, model, fn key, at ->
        if is_map(at), do: {:cont, at[key]}, else: {:halt, nil}
      end)

    if is_number(found) and number?.(found), do: found
  end

  @thinking_room %{low: 1024, medium: 4096, high: 8192, max: 16_384}
  @above_budget 201

  @doc """
  The `max_tokens` a call of a model with `abilities` at `effort` sends on `wire`, for an answer
  of at most `max_tokens`. On the OpenAI chat wire a model's thinking counts in its
  `max_tokens`, so a model that thinks gets room for it on top: 1024 tokens at effort `low`, 4096
  at `medium`, 8192 at `high` (and with no effort, the provider's own) and 16384 at `max`;
  `max_tokens` stays the answer's own budget, and a short step is not cut while it thinks
  (DeepSeek V4.1 Flash thinks about 60 tokens at `low` before a one-line answer).

  On the Messages wire a model that thinks with a budget (`thinking_budget`,
  `model_abilities/3`) is sent ReqLLM's budget for the effort, and its `max_tokens` must be above
  it: one that is not is raised to the budget and #{@above_budget} more, the number ReqLLM itself
  raises it to. With no effort no budget is sent. Every other call sends `max_tokens` as it is.
  The call sends this number and the budget gate prices its worst case from it.

      iex> abilities = %{thinking: true, thinking_budget: true}
      iex> MishkaAutomation.AI.Provider.most_tokens(64, abilities, :low, :anthropic)
      1225
      iex> MishkaAutomation.AI.Provider.most_tokens(4000, abilities, :low, :anthropic)
      4000
  """
  @spec most_tokens(pos_integer() | nil, map(), atom() | nil, atom()) :: pos_integer() | nil
  def most_tokens(max_tokens, %{thinking: true}, effort, :openai_chat)
      when is_integer(max_tokens),
      do: max_tokens + Map.get(@thinking_room, effort, @thinking_room.high)

  def most_tokens(max_tokens, %{thinking: true, thinking_budget: true}, effort, :anthropic)
      when is_integer(max_tokens) and not is_nil(effort) do
    case ReqLLM.Providers.Anthropic.map_reasoning_effort_to_budget(effort) do
      budget when max_tokens <= budget -> budget + @above_budget
      _below -> max_tokens
    end
  end

  def most_tokens(max_tokens, _abilities, _effort, _wire), do: max_tokens

  @doc """
  The chat models `llm_db` lists for the ReqLLM provider `provider` (`LLMDB.models/1`), with the
  prices refreshed since (`MishkaAutomation.Spend.Prices`), the way
  Knowledge's embedder reads its models (`MishkaAutomation.Knowledge.Embedder.ReqLlm.models/1`):
  no retired or deprecated one, none that only embeds or reranks, sorted by id, each with its
  name, its prices and its context window. The newest of each family (`family/1`, by its release
  date) is `current?`.
  """
  @spec catalog(atom()) :: [model()]
  def catalog(provider) when is_atom(provider) do
    found = provider |> listed() |> Enum.filter(&chat?/1)

    newest =
      found
      |> Enum.group_by(&family(&1.id))
      |> MapSet.new(fn {_family, models} ->
        Enum.max_by(models, &{&1.release_date || "", &1.id}).id
      end)

    found
    |> Enum.map(&Map.put(model(&1), :current?, MapSet.member?(newest, &1.id)))
    |> Enum.sort_by(& &1.id)
  end

  @doc """
  The family of the model id `id`: the id without its version numbers and its date, so the models
  of one line share it whatever their version.

      iex> MishkaAutomation.AI.Provider.family("claude-opus-5-5")
      "claude-opus"
      iex> MishkaAutomation.AI.Provider.family("claude-haiku-4-5-20251001")
      "claude-haiku"
      iex> MishkaAutomation.AI.Provider.family("gpt-6.2-sol")
      "gpt-sol"
  """
  @spec family(String.t()) :: String.t()
  def family(id) when is_binary(id),
    do: id |> String.split("-") |> Enum.reject(&(&1 =~ ~r/^[\d.]+$/)) |> Enum.join("-")

  @doc """
  What the model `id` of the ReqLLM provider `provider` can do, from `llm_db`'s capabilities:
  tool calls, typed output (a JSON schema), thinking set by effort, the prompt cache (it prices
  cache reads), tool search (an Anthropic model with tool calls) and pictures among what it takes in. Nothing for a model `llm_db`
  does not know.
  """
  @spec catalog_abilities(atom(), String.t()) :: abilities()
  def catalog_abilities(provider, id) when is_atom(provider) and is_binary(id) do
    case LLMDB.model(provider, id) do
      {:ok, found} -> found_abilities(found)
      _unknown -> %{}
    end
  end

  # The provider's models with the prices refreshed since `llm_db` was released.
  defp listed(provider), do: provider |> LLMDB.models() |> Prices.listed()

  defp chat?(%{retired: true}), do: false
  defp chat?(%{deprecated: true}), do: false
  defp chat?(%{capabilities: %{chat: true}}), do: true
  defp chat?(_model), do: false

  defp model(found) do
    %{
      id: found.id,
      name: found.name || found.id,
      price_in: found.cost && found.cost[:input],
      price_out: found.cost && found.cost[:output],
      price_cache_read: found.cost && found.cost[:cache_read],
      price_cache_write: found.cost && found.cost[:cache_write],
      context: found.limits && found.limits[:context],
      abilities: found_abilities(found)
    }
  end

  defp found_abilities(%{capabilities: capabilities, cost: cost, provider: provider} = found) do
    capabilities = capabilities || %{}
    tools? = match?(%{enabled: true}, capabilities[:tools])

    %{
      tools: tools?,
      typed_output: typed?(capabilities[:json]),
      thinking: match?(%{effort: %{supported: true}}, capabilities[:reasoning]),
      prompt_cache: is_map(cost) and is_number(cost[:cache_read]),
      tool_search: tools? and provider == :anthropic,
      pictures: takes_pictures?(found)
    }
  end

  defp typed?(%{schema: true}), do: true
  defp typed?(%{native: true}), do: true
  defp typed?(_json), do: false

  @doc """
  The ReqLLM model of `id` spoken on the OpenAI chat-completions wire, given as a map so ReqLLM
  never sends it to the Responses API (`ReqLLM.RequestPlan` routes a model it knows there). The
  address is the call's `base_url`.
  """
  @spec chat_spec(String.t()) :: map()
  def chat_spec(id) when is_binary(id),
    do: %{provider: :openai, id: id, extra: %{wire: %{protocol: "openai_chat"}}}

  @doc """
  The ReqLLM model of `id` spoken on the Anthropic Messages wire, given as a map so a model the
  catalog does not know is sent as it is. The address is the call's `base_url`.
  """
  @spec messages_spec(String.t()) :: map()
  def messages_spec(id) when is_binary(id),
    do: %{provider: :anthropic, id: id, extra: %{wire: %{protocol: "anthropic_messages"}}}

  # NarratorDoc matches words inside others ("provider"), not a doc that restates the name.
  # credo:disable-for-next-line ExSlop.Check.Readability.NarratorDoc
  @doc """
  The headers of one call of `module` on the provider row `provider`: Automation's user agent
  (`mishka-automation/<version>`) unless the row names its own, the row's `headers`, the
  provider's own (`headers/2`), and the row's `session_header` carrying `call.session` (a stable id
  of the conversation: the run and the step) when both are given. Header names are lower case,
  and a later one of the same name wins.
  """
  @spec headers(module(), map(), map()) :: [{String.t(), String.t()}]
  def headers(module, provider, call) do
    own =
      case function_exported?(module, :headers, 2) do
        true -> module.headers(provider, call)
        false -> []
      end

    [{"user-agent", user_agent()}]
    |> Kernel.++(Enum.to_list(provider[:headers] || %{}))
    |> Kernel.++(own)
    |> Kernel.++(session(provider[:session_header], call[:session]))
    |> Enum.map(fn {name, value} -> {String.downcase(to_string(name)), to_string(value)} end)
    |> Enum.reverse()
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.reverse()
  end

  defp session(name, id) when is_binary(name) and name != "" and is_binary(id) and id != "",
    do: [{name, id}]

  defp session(_name, _id), do: []

  @doc "The user agent every model call sends: `mishka-automation/<version>`."
  @spec user_agent() :: String.t()
  def user_agent,
    do: "mishka-automation/" <> (:mishka_automation |> Application.spec(:vsn) |> to_string())
end
