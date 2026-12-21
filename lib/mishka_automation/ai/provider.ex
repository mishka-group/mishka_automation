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
    * `tone`: the tone of its tile on the Settings page (`:l`, `:g`, `:b`, `:a`, `:r` or `:n`).

  And its four callbacks, each handed the provider row as a plain map (`kind`, `base_url`, `wire`,
  `headers`, `session_header`):

    * `models/1` the models it offers, read from `llm_db` (`catalog/1`) for a hosted provider, none
      for one whose models are added by hand. Each is a `t:model/0`.
    * `spec/2` the ReqLLM model for one id (`t:ReqLLM.model_input/0`): a catalog string such as
      `"anthropic:claude-opus-5-5"`, or a map for an address ReqLLM does not know.
    * `headers/2` (optional) the extra headers of one call. The row's own headers, its session
      header and a user agent are added for every provider by `headers/3` here.
    * `abilities/1` what a model can do, a `t:abilities/0`; an ability it leaves out is false.

  No model is called here: the call is `MishkaAutomation.AI.Call`'s (#256). The test kit is
  `MishkaAutomation.Test.AIProviderCase`.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  @typedoc "What a model can do. A missing ability is false."
  @type abilities :: %{
          optional(:tools) => boolean(),
          optional(:typed_output) => boolean(),
          optional(:thinking) => boolean(),
          optional(:prompt_cache) => boolean(),
          optional(:tool_search) => boolean()
        }

  @typedoc """
  A model a provider offers: its id, its name, its prices in dollars for a million tokens in and
  out (nil when not known), its context window in tokens (nil when not known) and its abilities.
  """
  @type model :: %{
          required(:id) => String.t(),
          required(:name) => String.t(),
          optional(:price_in) => number() | nil,
          optional(:price_out) => number() | nil,
          optional(:context) => pos_integer() | nil,
          optional(:abilities) => abilities()
        }

  @abilities [:tools, :typed_output, :thinking, :prompt_cache, :tool_search]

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

    callback :models, [provider :: map()], [model()],
      doc: "The models it offers for the provider row `provider`."

    callback :spec, [provider :: map(), id :: String.t()], ReqLLM.model_input(),
      doc: "The ReqLLM model of the model `id` on the provider row `provider`."

    callback :headers, [provider :: map(), call :: map()], [{String.t(), String.t()}],
      optional: true,
      doc: "The extra headers of one call, besides the row's own (`headers/3`)."

    callback :abilities, [id :: String.t()], abilities(), doc: "What the model `id` can do."
  end

  @doc "Every ability a model may have, in the order a page shows them."
  @spec ability_names() :: [atom()]
  def ability_names, do: @abilities

  @doc "The provider kind of `key`, when it is installed."
  @spec fetch(String.t() | nil) :: {:ok, module()} | :error
  def fetch(key), do: MishkaAutomation.Plugins.fetch(:model_providers, key)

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
  The chat models `llm_db` lists for the ReqLLM provider `provider` (`LLMDB.models/1`), the way
  Knowledge's embedder reads its models (`MishkaAutomation.Knowledge.Embedder.ReqLlm.models/1`):
  no retired or deprecated one, none that only embeds or reranks, sorted by id, each with its
  name, its prices and its context window.
  """
  @spec catalog(atom()) :: [model()]
  def catalog(provider) when is_atom(provider) do
    provider
    |> LLMDB.models()
    |> Enum.filter(&chat?/1)
    |> Enum.map(&model/1)
    |> Enum.sort_by(& &1.id)
  end

  @doc """
  What the model `id` of the ReqLLM provider `provider` can do, from `llm_db`'s capabilities:
  tool calls, typed output (a JSON schema), thinking set by effort, the prompt cache (it prices
  cache reads) and tool search (an Anthropic model with tool calls). Nothing for a model `llm_db`
  does not know.
  """
  @spec catalog_abilities(atom(), String.t()) :: abilities()
  def catalog_abilities(provider, id) when is_atom(provider) and is_binary(id) do
    case LLMDB.model(provider, id) do
      {:ok, found} -> found_abilities(found)
      _unknown -> %{}
    end
  end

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
      context: found.limits && found.limits[:context],
      abilities: found_abilities(found)
    }
  end

  defp found_abilities(%{capabilities: capabilities, cost: cost, provider: provider}) do
    capabilities = capabilities || %{}
    tools? = match?(%{enabled: true}, capabilities[:tools])

    %{
      tools: tools?,
      typed_output: typed?(capabilities[:json]),
      thinking: match?(%{effort: %{supported: true}}, capabilities[:reasoning]),
      prompt_cache: is_map(cost) and is_number(cost[:cache_read]),
      tool_search: tools? and provider == :anthropic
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
