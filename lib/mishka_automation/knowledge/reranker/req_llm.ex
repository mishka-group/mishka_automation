# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Reranker.ReqLlm do
  @moduledoc """
  The core reranker `req_llm`: `ReqLLM.rerank/2` on one of the site's model providers
  (`MishkaAutomation.ModelProvider`), for every kind of provider that says it reranks
  (`c:MishkaAutomation.AI.Provider.reranks/1`: "Another provider" at Cohere's address). It is off
  until a site picks one of its models (`MishkaAutomation.Knowledge.Reranker.pick/3`).

      %{"reranker" => "req_llm", "model" => "rerank-v3.5", "settings" => %{"provider" => "cohere"}}

  Its one setting is `provider`, the slug of a provider of the site; the model is the provider's
  own id. A call goes the way an embedding's does (`MishkaAutomation.AI.OnProvider`): the
  budget gate and the other plugins that check model calls, the provider's address, its keys in
  order, its requests a minute, its usage row. No retry inside the call (`max_retries: 0`),
  and at most `receive_timeout` milliseconds (10 seconds): a reranker that does not answer, is
  asked to slow down, or is held by a budget leaves the fused order.

  Its cost is its tokens at the price the site typed for the model, else what `llm_db` says the
  call cost; Cohere bills by the search, which `llm_db` has no price for, so its row says "no known
  price" until the site types one.

      config :mishka_automation, MishkaAutomation.Knowledge.Reranker.ReqLlm,
        receive_timeout: 10_000,
        req_http_options: []

  `req_http_options` is merged into every call: the suite sends them to `Req.Test`.
  """

  defmodule Settings do
    @moduledoc "What the `req_llm` reranker keeps: the slug of the site's model provider it calls."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :provider, String.t(),
        derives: "sanitize(trim) validate(optional=[string, not_empty, max_len=80])"
    end
  end

  use MishkaAutomation.Knowledge.Reranker,
    key: "req_llm",
    label: "A model provider",
    summary: "Orders the best hits with a rerank model of one of the site's model providers.",
    settings: Settings

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.OnProvider

  @impl true
  def offers(site_id), do: OnProvider.offers(site_id, :reranks)

  @impl true
  def models(%{site_id: site_id, settings: %{"provider" => slug}})
      when is_binary(site_id) and is_binary(slug) do
    for %{key: ^slug, models: models} <- offers(site_id),
        model <- models,
        do: %{id: model.id, label: model.name}
  end

  def models(_no_provider), do: []

  @impl true
  def model(%{site_id: site_id, settings: settings}, id) do
    with {:ok, %{model: model}} <- OnProvider.find(site_id, settings["provider"], id, :reranks),
         do: {:ok, %{id: model.id, label: model.name}}
  end

  @impl true
  def rerank(question, documents, %{model: id}, %{site_id: site_id, settings: settings} = context) do
    with {:ok, found} <- OnProvider.find(site_id, settings["provider"], id, :reranks),
         {:ok, %{results: results}, _spent} <-
           OnProvider.call(
             site_id,
             found,
             [texts: [question | documents], who: context[:who]] ++ opts(),
             fn [question | documents], options ->
               ReqLLM.rerank(
                 found.model.spec,
                 [query: question, documents: documents, max_retries: 0] ++ options
               )
             end
           ) do
      {:ok, Enum.map(results, &%{index: &1.index, score: &1[:relevance_score]})}
    else
      {:held, sentence} -> {:held, sentence}
      {:snooze, _seconds} -> {:error, gettext("The provider asked to slow down.")}
      {:error, sentence} -> {:error, sentence}
    end
  end

  defp opts do
    env = Application.get_env(:mishka_automation, __MODULE__, [])

    [
      kind: :rerank,
      job: "knowledge.rerank",
      counted: &counted/1,
      receive_timeout: Keyword.get(env, :receive_timeout, 10_000),
      could_not: &gettext("The provider could not rerank these hits: {$why}", why: &1),
      req_http_options: Keyword.get(env, :req_http_options, [])
    ]
  end

  defp counted(%{meta: %{} = meta}),
    do: %{
      tokens:
        get_in(meta, [:tokens, :input_tokens]) || get_in(meta, [:billed_units, :input_tokens]),
      cost: meta[:total_cost]
    }

  defp counted(_unsaid), do: %{}
end
