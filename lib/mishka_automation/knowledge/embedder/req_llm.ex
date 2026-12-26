# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Embedder.ReqLlm do
  @moduledoc """
  The core embedder `req_llm`: `ReqLLM.embed/3` on one of the site's model providers
  (`MishkaAutomation.ModelProvider`), for every kind of provider that says it embeds
  (`c:MishkaAutomation.AI.Provider.embeds/1`: OpenAI, Google, a model on the site's own server, and
  any address that speaks the OpenAI wire).

      %{embedder: "req_llm", model: "text-embedding-3-small", settings: %{"provider" => "openai"}}

  Its setting is `provider`, the slug of a provider of the site; the model is the provider's
  own id. A model picked from the provider's own list (`MishkaAutomation.AI.OnProvider.listed/2`)
  keeps what the list said of it beside: `price_in`, its price in dollars for a million tokens, and
  `context`, the tokens of one text. They count when neither the site nor `llm_db` names them. A
  model whose vectors are larger than Knowledge keeps is asked for smaller ones: `dimensions`
  (`MishkaAutomation.KnowledgeVector.asked_size/1`), which only some models can give. A call goes the way a model call does (`MishkaAutomation.AI.OnProvider`): past the
  budget gate and the other plugins that check model calls, to the
  provider's address, with its keys in order (a refused key tries the next, the spare ones last),
  inside its requests and tokens a minute, with its headers, and it keeps its usage row. A provider that is gone, turned off or
  not connected, one with no key for runs that start by themselves, and a model it does not embed
  with are each a sentence, and no call is made.

  The models, their sizes and their prices are the provider kind's, from `llm_db`, so no price is
  typed here; tokens come back with each answer (`return_usage: true`). For a provider that counts
  no tokens for embeddings (Google's Gemini API) they are an estimate of the texts. A model the provider does not
  list (a local one, `nomic-embed-text`) is named by its id, and its size is learned from its first
  answer. A server inside the network is refused as a step's address is
  (`MishkaAutomation.StepType.Net`) unless the host allows private hosts
  (`config :mishka_automation, allow_private_hosts: true`), and nothing runs inside the CMS node.

  `purpose` is sent where the provider has a word for it (Google's `task_type`); a provider's
  "slow down" (429, 503 or 529), and a provider over its own limit a minute, snoozes the batch (for
  `slow_down_seconds`, 30 unless the app env names another, when the provider names no time), with
  no retry inside the call (`max_retries: 0`), so a batch never holds its job's lock while it
  waits: the embed job retries. A provider that answers nothing within `receive_timeout` (30 seconds
  unless the app env names another, or the provider's own time when that is shorter) fails the
  call; a question, which a person's search waits for, has `query_timeout` (10 seconds). Its cost is the tokens the provider counted at the model's price (ReqLLM's own `total_cost`
  rounds a small batch to 0): the site's own price of the model when it typed one, else the listed
  one.

  Any other refusal is a sentence with the provider's own reason: its HTTP status and the message
  of its answer ("The provider answered 400: API key not valid."), or what kept it from answering.
  The key is cut out of it wherever the provider repeated it.

      config :mishka_automation, MishkaAutomation.Knowledge.Embedder.ReqLlm,
        slow_down_seconds: 30,
        receive_timeout: 30_000,
        query_timeout: 10_000,
        req_http_options: []

  `req_http_options` is merged into every call: the suite sends them to `Req.Test`.
  """

  defmodule Settings do
    @moduledoc """
    What the `req_llm` embedder keeps: the slug of the site's model provider it calls, and the
    price, the context and the size asked of a model picked from that provider's own list.
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :provider, String.t(),
        derives: "sanitize(trim) validate(optional=[string, not_empty, max_len=80])"

      field :price_in, number(), derives: "validate(optional=[number, min_len=0, max_len=10000])"

      field :context, pos_integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=100000000])"

      field :dimensions, pos_integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=4000])"
    end
  end

  use MishkaAutomation.Knowledge.Embedder,
    key: "req_llm",
    label: "A model provider",
    summary: "Embeds with one of the site's model providers: an API or a server of your own.",
    settings: Settings

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.OnProvider

  @purposes %{document: "RETRIEVAL_DOCUMENT", query: "RETRIEVAL_QUERY"}
  @jobs %{document: "knowledge.embed", query: "knowledge.query"}

  @impl true
  def offers(site_id), do: OnProvider.offers(site_id, :embeds)

  @impl true
  defdelegate listed(site_id, slug), to: OnProvider

  @impl true
  def without(site_id), do: OnProvider.without(site_id, :embeds)

  @impl true
  def models(%{site_id: site_id, settings: %{"provider" => slug}})
      when is_binary(site_id) and is_binary(slug) do
    for %{key: ^slug, models: models} <- offers(site_id), model <- models, do: shaped(model, true)
  end

  def models(_no_provider), do: []

  @impl true
  def model(%{site_id: site_id, settings: settings}, id) do
    with {:ok, found} <- find(site_id, settings, id),
         do: {:ok, found.model |> shaped(found.listed?) |> Map.put(:found, found)}
  end

  defp find(site_id, settings, id) do
    with {:ok, %{model: model} = found} <-
           OnProvider.find(site_id, settings["provider"], id, :embeds) do
      kept = %{
        price_in: model[:price_in] || settings["price_in"],
        context: model[:context] || settings["context"],
        dimensions: settings["dimensions"] || model[:dimensions],
        asked_size: settings["dimensions"]
      }

      {:ok, %{found | model: Map.merge(model, kept)}}
    end
  end

  # A model its provider does not list says neither its batch nor its context: both are kept small.
  defp shaped(model, listed?) do
    %{
      id: model.id,
      label: model.name,
      dimensions: model[:dimensions],
      max_batch: if(listed?, do: 64, else: 32),
      max_tokens: model[:context] || 512,
      price: model[:price_in]
    }
  end

  @impl true
  def embed(texts, %{model: id, purpose: purpose}, %{site_id: site_id} = context) do
    with {:ok, found} <- found(context, id),
         {:ok, %{embedding: vectors}, %{tokens: tokens, cost: cost}} <-
           OnProvider.call(
             site_id,
             found,
             [texts: texts, who: context[:who]] ++ opts(purpose),
             &ReqLLM.embed(found.model.spec, &1, asked(&2, found, purpose))
           ),
         do: {:ok, %{vectors: vectors, tokens: tokens, cost: cost}}
  end

  defp found(%{found: %{model: %{id: id}} = found}, id), do: {:ok, found}

  defp found(%{site_id: site_id, settings: settings}, id), do: find(site_id, settings, id)

  defp asked(options, %{provider: %{wire: :google}}, purpose),
    do: [return_usage: true, provider_options: [task_type: @purposes[purpose]]] ++ options

  defp asked(options, %{model: %{asked_size: size}}, _purpose) when is_integer(size),
    do: [return_usage: true, dimensions: size] ++ options

  defp asked(options, _found, _purpose), do: [return_usage: true] ++ options

  defp opts(purpose),
    do: [
      kind: :embed,
      job: @jobs[purpose],
      counted: &%{tokens: &1.usage[:input_tokens]},
      receive_timeout: timeout(purpose),
      slow_down: slow_down_seconds(),
      could_not: &gettext("The provider could not embed these texts: {$why}", why: &1),
      req_http_options: Keyword.get(env(), :req_http_options, [])
    ]

  # A question is a person's search, which goes on by its words rather than wait.
  defp timeout(:query),
    do: min(Keyword.get(env(), :query_timeout, 10_000), receive_timeout())

  defp timeout(:document), do: receive_timeout()

  @doc "How long a batch waits after the provider asked to slow down, in seconds."
  @spec slow_down_seconds() :: pos_integer()
  def slow_down_seconds, do: Keyword.get(env(), :slow_down_seconds, 30)

  @doc "How long a call waits for the provider's answer, in milliseconds."
  @spec receive_timeout() :: pos_integer()
  def receive_timeout, do: Keyword.get(env(), :receive_timeout, 30_000)

  defp env, do: Application.get_env(:mishka_automation, __MODULE__, [])
end
