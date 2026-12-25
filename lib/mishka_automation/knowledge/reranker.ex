# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Reranker do
  @moduledoc """
  What orders the best hits of a search again (`docs/knowledge.md`, "Search", step 7), once they
  are fused and verified: a model that reads the question beside each hit's text ranks better
  than the two arms alone. None is needed, and none is on until a site picks a model
  (`pick/3`): a search with no reranker answers the fused order. The core's is `req_llm`
  (`MishkaAutomation.Knowledge.Reranker.ReqLlm`, `ReqLLM.rerank/2`, Cohere's rerank models and
  every provider ReqLLM reranks with); an extension adds its own on `"knowledge:rerankers"`
  (`MishkaAutomation.Plugins`):

      defmodule MyExtension.Knowledge.Reranker do
        use MishkaAutomation.Knowledge.Reranker,
          key: "my_extension.reranker",
          label: "My reranking service",
          summary: "Orders the hits on our own server."

        @impl true
        def models(_context), do: [%{id: "rank-v1", label: "Rank v1"}]

        @impl true
        def rerank(question, documents, %{model: model}, _context) do
          with {:ok, scores} <- MyExtension.Api.rerank(model, question, documents),
               do: {:ok, Enum.map(scores, &%{index: &1.index, score: &1.score})}
        end
      end

  `rerank/4` is handed the question, the documents (each hit's title and passages, in the fused
  order), `%{model:}` and `%{site_id:, settings:, who:}`, and answers `{:ok, [%{index:, score:}]}`
  best first, `index` being a document's place in the list it was handed (from 0),
  `{:held, sentence}` when a budget, a cap or a plugin stopped the call, or `{:error, sentence}`.
  It calls its service and nothing else; one that calls a model provider of the site through
  `MishkaAutomation.AI.OnProvider.call/4` passes the budget gate and keeps its usage row. `models/1`, `model/2` and `offers/1`
  (the last two optional) are what an embedder's are (`MishkaAutomation.Knowledge.Embedder`): the
  models it offers for `%{site_id:, settings:}`, one of them by its id, and the site's model
  providers it reranks with.

  ## Only what the reader may read

  A reranker is handed only hits the search already answered: filtered by the reader before
  ranking, and a linked record read again as the reader (`MishkaAutomation.Knowledge.Search`).
  It never widens what a reader finds: it reorders the best `candidates/0` (30) and the answer
  is the first `limit` of its order.

  ## Checked, never trusted

  `order/5` is how Knowledge calls it, inside the span below: an index that is not one of the
  documents, or one named twice, is dropped and told on
  `[:mishka_cms, :automation_knowledge, :plugin, :dropped]`; a document it left out follows the
  ones it ranked, in the fused order. A call that fails, is held or answers anything else keeps
  the fused order and says why, so a reranker that is down never empties a search.

  ## The site's choice

  Kept in the core's settings under `"automation.knowledge.reranker"` (`site/1` reads it from
  the core's memory, no query): `%{"reranker" => key, "model" => id, "settings" => map}`. A key
  no installed plugin answers is off.

  ## Telemetry

  Span `[:mishka_cms, :automation_knowledge, :rerank]`: start metadata `site_id`, `reranker`,
  `model`; stop measurement `count` (the hits handed), metadata `outcome` (`:ok`, `:held`,
  `:failed`).
  Never a question or a text.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.{Eval, Helpers, Parser}
  alias MishkaAutomation.Settings.Store

  @span [:mishka_cms, :automation_knowledge, :rerank]
  @key "automation.knowledge.reranker"
  @candidates 30

  @typedoc "A model a reranker offers."
  @type model :: %{required(:id) => String.t(), optional(:label) => String.t()}

  @typedoc "What one call answers."
  @type answer ::
          {:ok, [%{index: non_neg_integer(), score: number() | nil}]}
          | {:held, String.t()}
          | {:error, term()}

  @typedoc "A site's reranker, as `site/1` reads it."
  @type picked :: %{module: module(), key: String.t(), model: String.t(), settings: map()}

  guardedstruct do
    callback :models, [context :: map()], [model()],
      doc: "The models it offers a site with these settings."

    callback :model,
             [context :: map(), id :: String.t()],
             {:ok, model()} | {:error, String.t()} | :error,
             doc: "Finds a model by id, or says why it cannot be used now.",
             optional: true

    callback :offers, [site_id :: String.t()], [MishkaAutomation.Knowledge.Embedder.offer()],
      doc: "The site's model providers it can rerank with, and their models.",
      optional: true

    callback :rerank,
             [
               question :: String.t(),
               documents :: [String.t()],
               ask :: %{model: String.t()},
               context :: map()
             ],
             answer(),
             doc: "Orders `documents` for `question`, best first."
  end

  @doc "The span of one call to a reranker."
  @spec span_event() :: [atom()]
  def span_event, do: @span

  @doc "The settings key a site's reranker is kept under."
  @spec key() :: String.t()
  def key, do: @key

  @doc "How many of the best hits a reranker is handed: 30."
  @spec candidates() :: pos_integer()
  def candidates, do: @candidates

  @doc "The reranker of `key`, when it is installed."
  @spec fetch(String.t() | nil) :: {:ok, module()} | :error
  def fetch(key), do: MishkaAutomation.Plugins.fetch(:knowledge_rerankers, key)

  @doc "The reranker `site_id` picked, or nil while none is on (no query)."
  @spec site(String.t()) :: picked() | nil
  def site(site_id) do
    with %{"reranker" => key, "model" => model} = kept when is_binary(model) and model != "" <-
           Store.own(@key, site_id),
         {:ok, module} <- fetch(key) do
      %{module: module, key: key, model: model, settings: kept["settings"] || %{}}
    else
      _off -> nil
    end
  end

  @doc """
  Turns `site_id`'s reranker on as `actor` (who holds Automation's settings area):
  `%{"reranker" => key, "model" => id, "settings" => map}`. A reranker that is not installed, or
  a model it does not offer, is refused with a sentence. The site's eval suite runs again, so its
  numbers show the change.
  """
  @spec pick(map(), String.t(), map()) :: :ok | {:error, String.t()}
  def pick(actor, site_id, %{"reranker" => key, "model" => model} = attrs) do
    settings = attrs["settings"] || %{}

    with {:ok, module} <- installed(key),
         {:ok, _model} <- model(module, %{site_id: site_id, settings: settings}, model),
         {:ok, _kept} <-
           Store.put(actor, site_id, @key, %{
             "reranker" => key,
             "model" => model,
             "settings" => settings
           }) do
      Eval.ask(site_id, "settings")
    else
      :error -> {:error, gettext("The reranker does not offer this model.")}
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      {:error, _refused} -> {:error, gettext("You may not change the search settings.")}
    end
  end

  def pick(_actor, _site_id, _attrs), do: {:error, gettext("Pick a reranker and its model.")}

  defp installed(key) do
    with :error <- fetch(key), do: {:error, gettext("No installed plugin reranks this way.")}
  end

  @doc """
  The model `id` of `reranker` for `context` (a map with `site_id` and `settings`): found by its
  own `model/2` when it has one, else among `models/1`. `{:error, sentence}` is the reranker's own
  reason, `:error` that it does not offer the model.
  """
  @spec model(module(), map(), String.t()) :: {:ok, model()} | {:error, String.t()} | :error
  def model(reranker, context, id) do
    case function_exported?(reranker, :model, 2) do
      true ->
        reranker.model(context, id)

      false ->
        case Enum.find(reranker.models(context), &(&1.id == id)) do
          nil -> :error
          model -> {:ok, model}
        end
    end
  end

  @doc "Turns `site_id`'s reranker off as `actor`: search answers the fused order again."
  @spec off(map(), String.t()) :: :ok | {:error, String.t()}
  def off(actor, site_id) do
    case Store.put(actor, site_id, @key, %{}) do
      {:ok, _kept} -> Eval.ask(site_id, "settings")
      {:error, _refused} -> {:error, gettext("You may not change the search settings.")}
    end
  end

  @doc """
  The places of `documents` (from 0) in the order `picked` gives them for `question` (see the
  moduledoc): its order, checked, then the ones it left out; the fused order when the call is
  held or fails. `who` is who and what the call is for
  (`t:MishkaAutomation.AI.OnProvider.who/0`). Answers `{places, :ok}`, or
  `{places, {:held | :failed, sentence}}`.
  """
  @spec order(picked(), String.t(), [String.t()], String.t(), map()) ::
          {[non_neg_integer()], :ok | {:held | :failed, String.t()}}
  def order(picked, question, documents, site_id, who \\ %{})
  def order(_picked, _question, [], _site_id, _who), do: {[], :ok}

  def order(%{module: module} = picked, question, documents, site_id, who) do
    count = length(documents)
    start = %{site_id: site_id, reranker: picked.key, model: picked.model}
    context = %{site_id: site_id, settings: picked.settings, who: who}

    :telemetry.span(@span, start, fn ->
      {places, outcome} =
        fn -> module.rerank(question, documents, %{model: picked.model}, context) end
        |> Helpers.apart()
        |> checked(module, count)

      {{places, outcome}, %{count: count}, Map.put(start, :outcome, named(outcome))}
    end)
  end

  defp named({why, _sentence}), do: why
  defp named(:ok), do: :ok

  defp checked({:ok, ranked}, module, count) when is_list(ranked) do
    places = for %{index: index} <- ranked, is_integer(index), index in 0..(count - 1), do: index
    unique = Enum.uniq(places)

    if length(unique) != length(ranked), do: Parser.dropped(module, :order)

    {unique ++ Enum.reject(0..(count - 1), &(&1 in unique)), :ok}
  end

  defp checked({:held, sentence}, _module, count) when is_binary(sentence),
    do: {Enum.to_list(0..(count - 1)), {:held, sentence}}

  defp checked({:error, why}, _module, count),
    do: {Enum.to_list(0..(count - 1)), {:failed, failed(why)}}

  defp checked(_other, module, count) do
    Parser.dropped(module, :answer)
    {Enum.to_list(0..(count - 1)), {:failed, failed(nil)}}
  end

  defp failed(sentence) when is_binary(sentence), do: sentence
  defp failed(_unsaid), do: gettext("The reranker could not answer.")
end
