# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Embedder do
  @moduledoc """
  What turns texts into vectors (`docs/knowledge.md`, "Embedding"), so search finds a note by
  meaning as well as by its words. None is needed: a site with no embedder searches by words. The
  core's is `req_llm` (`MishkaAutomation.Knowledge.Embedder.ReqLlm`, every provider ReqLLM
  embeds with, a local model on Ollama or LM Studio among them); an extension adds its own on
  `"knowledge:embedders"` (`MishkaAutomation.Plugins`):

      defmodule MyExtension.Knowledge.Embedder do
        use MishkaAutomation.Knowledge.Embedder,
          key: "my_extension.embedder",
          label: "My embedding service",
          summary: "Embeds text on our own server."

        @impl true
        def models(_context), do: [%{id: "small-v2", dimensions: 768, max_batch: 64, max_tokens: 512}]

        @impl true
        def embed(texts, %{model: model, purpose: purpose}, _context) do
          with {:ok, body} <- MyExtension.Api.embed(model, purpose, texts),
               do: {:ok, %{vectors: body.vectors, tokens: body.tokens, cost: nil}}
        end
      end

  `models/1` is handed the context, `%{site_id:, settings:}` (the site, and the space's settings: a
  map with string keys, as `settings/2` kept them) and answers the models it offers: `id`,
  `dimensions` (nil when the model does not say: the first answer decides), `max_batch` (the texts
  one call takes), `max_tokens` (the tokens of one text) and, when known, `price` (the cost of a
  million tokens, in dollars). `model/2` (optional) finds a model by id among more than `models/1`
  lists, as a local model with any name, and may say in a sentence why it cannot be used now. What
  it read to find it may go in the model's `found`, which `embed/3` is handed back in its context,
  so a batch reads it once.

  `offers/1` (optional) is for an embedder that works through the site's model providers
  (`MishkaAutomation.ModelProvider`): handed a site's id, it answers the providers that can embed,
  `[%{key: slug, label: name, models: [%{id:, name:}], any?: boolean}]` (`any?` when a model it
  does not list may be named by its id). Settings then asks for a provider first and offers its
  models, and keeps the pick as `"provider"` in the space's settings, so its settings module needs
  a `provider` field. `listed/2` (optional) then answers the own list of a provider with `any?` and no
  model named here, asked over the network once as Settings opens; what it says of the picked model
  comes with the settings as `price_in`, `context` and `dimensions` (the size to ask of a model whose
  own is too large), kept when the settings module has those fields. `without/1` (optional) names the
  connected providers that cannot embed, for a site that has none that can. Its settings may have a `connection` field instead: Settings asks for one of
  the site's connections.

  `embed/3` is handed the texts, `%{model:, purpose:, dimensions:}` (`purpose` is `:document`
  for a piece and `:query` for a question, since several providers embed the two differently)
  and the context, `%{site_id:, settings:, found:, who:}`, and answers one of:

    * `{:ok, %{vectors: [[float]], tokens: integer, cost: number | nil}}`, a vector per text in
      their order;
    * `{:snooze, seconds}`, the provider asked to slow down: the batch runs again later, and
      nothing is kept twice;
    * `{:held, sentence}`, a budget, a provider's cap or a plugin stopped the call before it was
      sent: the batch waits, and a search goes on by its words;
    * `{:error, sentence}`, a sentence a person reads under the space.

  It calls its service and nothing else: no row, no cache, no retry (the embed job retries). In a
  memory run it is called in a process of its own, so what it builds does not count against the
  run's memory (`MishkaAutomation.Knowledge.Helpers.apart/1`).

  **What a call costs** is counted by `MishkaAutomation.AI.OnProvider.call/4`: an embedder that
  calls one of the site's model providers through it, handing on the context's `who`, passes the
  budget gate and keeps its usage row as the core's does. One that asks a service of its own is
  not stopped by a budget and keeps no usage row; the `cost` it answers shows on its space.

  A small space's first question on a node is followed by a `:document` call with eight short sentences
  (`MishkaAutomation.Knowledge.Spaces.keep_plain/2`).

  `embed/6` here is how Knowledge calls it, inside the span below, and checks the answer: a
  vector count or size that does not match, or a number that is not one, is refused and told on
  `[:mishka_cms, :automation_knowledge, :plugin, :dropped]`. The test kit is
  `MishkaAutomation.Test.KnowledgeEmbedderCase`; `MishkaAutomation.Test.Knowledge.stub_embedder/2`
  starts a site on a test embedder whose "meaning" the test decides.

  ## Telemetry

  Span `[:mishka_cms, :automation_knowledge, :embed]`: start metadata `site_id`, `embedder`,
  `model`, `purpose`, `count`; stop measurements `count`, `tokens` and `cost` (0 when unknown),
  metadata `outcome` (`:ok`, `:snoozed`, `:held`, `:failed`). Never a text.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.{Helpers, Parser}
  alias MishkaAutomation.KnowledgeVector

  @span [:mishka_cms, :automation_knowledge, :embed]

  @typedoc "A model an embedder offers."
  @type model :: %{
          required(:id) => String.t(),
          required(:dimensions) => pos_integer() | nil,
          required(:max_batch) => pos_integer(),
          required(:max_tokens) => pos_integer(),
          optional(:price) => number() | nil,
          optional(:label) => String.t(),
          optional(:found) => term()
        }

  @typedoc "The site a call is for and the settings kept for it."
  @type context :: %{
          required(:site_id) => String.t() | nil,
          required(:settings) => map(),
          optional(:found) => term(),
          optional(:who) => map()
        }

  @typedoc "A model provider of the site an embedder or a reranker works through (`offers/1`)."
  @type offer :: %{key: String.t(), label: String.t(), models: [map()], any?: boolean()}

  @typedoc """
  A connected provider that cannot embed (`without/1`). `address?` when it is at an address of its
  own, whose service may embed at another one of the same host.
  """
  @type without :: %{slug: String.t(), name: String.t(), address?: boolean()}

  @typedoc "What one call is asked."
  @type ask :: %{
          model: String.t(),
          purpose: :document | :query,
          dimensions: pos_integer() | nil
        }

  @typedoc "What one call answers."
  @type answer ::
          {:ok, %{vectors: [[float()]], tokens: non_neg_integer(), cost: number() | nil}}
          | {:snooze, pos_integer()}
          | {:held, String.t()}
          | {:error, String.t()}

  guardedstruct do
    callback :models, [context :: context()], [model()],
      doc: "The models it offers a site with these settings."

    callback :model,
             [context :: context(), id :: String.t()],
             {:ok, model()} | {:error, String.t()} | :error,
             doc: "Finds a model by id, among more than `models/1` lists.",
             optional: true

    callback :offers, [site_id :: String.t()], [offer()],
      doc: "The site's model providers it can embed with, and their models.",
      optional: true

    callback :listed,
             [site_id :: String.t(), slug :: String.t()],
             {:ok, [map()]} | {:error, String.t()},
             doc: "The models that embed in the own list of the provider `slug`, asked now.",
             optional: true

    callback :without, [site_id :: String.t()], [without()],
      doc: "The site's connected model providers that cannot embed.",
      optional: true

    callback :embed, [texts :: [String.t()], ask :: ask(), context :: context()], answer(),
      doc: "Embeds `texts`, in their order."
  end

  @doc "The span of one call to an embedder."
  @spec span_event() :: [atom()]
  def span_event, do: @span

  @doc "The embedder of `key`, when it is installed."
  @spec fetch(String.t() | nil) :: {:ok, module()} | :error
  def fetch(key), do: MishkaAutomation.Plugins.fetch(:knowledge_embedders, key)

  @doc """
  The model `id` of `embedder` for `context` (a map with `site_id` and `settings`, as a space is):
  found by its own `model/2` when it has one, else among `models/1`, with its `max_batch` and
  `max_tokens` at least 1. `{:error, sentence}` is the embedder's own reason, `:error` that it does
  not offer the model.
  """
  @spec model(module(), map(), String.t()) ::
          {:ok, model()} | {:error, String.t()} | :error
  def model(embedder, context, id) do
    context = %{site_id: context.site_id, settings: context.settings || %{}}

    case function_exported?(embedder, :model, 2) do
      true -> embedder.model(context, id)
      false -> embedder.models(context) |> Enum.find(&(&1.id == id)) |> found()
    end
    |> case do
      {:ok, %{id: id, max_batch: batch, max_tokens: tokens} = model}
      when is_binary(id) and is_integer(batch) and is_integer(tokens) ->
        {:ok, %{model | max_batch: max(batch, 1), max_tokens: max(tokens, 1)}}

      {:error, sentence} when is_binary(sentence) ->
        {:error, sentence}

      _none ->
        :error
    end
  end

  defp found(nil), do: :error
  defp found(model), do: {:ok, model}

  @doc """
  The settings `embedder` keeps, built by its `settings` module (a guarded_struct) from `attrs`:
  `{:ok, map}` of the plain values that are set, to keep on the space, or `{:error, sentence}`. An embedder with
  no settings module keeps none.
  """
  @spec settings(module(), map()) :: {:ok, map()} | {:error, String.t()}
  def settings(embedder, attrs) do
    case embedder.info().settings do
      nil ->
        {:ok, %{}}

      module ->
        case module.builder(attrs || %{}) do
          {:ok, built} ->
            {:ok, built |> Map.from_struct() |> Enum.reject(&unset?/1) |> Map.new(&kept/1)}

          {:error, _errors} ->
            {:error, gettext("The embedder's settings are not right.")}
        end
    end
  end

  defp unset?({_key, value}), do: is_nil(value)
  defp kept({key, value}), do: {to_string(key), value}

  @doc """
  Embeds `texts` with `embedder` (see the moduledoc), inside the span, and checks the answer.
  `space` names the model, the settings, the site and the size the vectors must have; `model` is
  the space's model when the caller found it already (`model/3`), and `who` who and what the call
  is for (`t:MishkaAutomation.AI.OnProvider.who/0`), for its usage row and its budgets.
  """
  @spec embed(module(), [String.t()], :document | :query, map(), model() | nil, map()) ::
          answer()
  def embed(embedder, texts, purpose, space, model \\ nil, who \\ %{}) do
    count = length(texts)

    start = %{
      site_id: space.site_id,
      embedder: space.embedder,
      model: space.model,
      purpose: purpose,
      count: count
    }

    :telemetry.span(@span, start, fn ->
      ask = %{model: space.model, purpose: purpose, dimensions: space.dimensions}

      context = %{
        site_id: space.site_id,
        settings: space.settings,
        found: model && model[:found],
        who: who
      }

      fn -> embedder.embed(texts, ask, context) end
      |> Helpers.apart()
      |> checked(embedder, count, space.dimensions)
      |> told(start)
    end)
  end

  defp checked({:ok, %{vectors: vectors} = answer}, embedder, count, dimensions)
       when is_list(vectors) do
    sizes = vectors |> Enum.map(&size/1) |> Enum.uniq()
    largest = KnowledgeVector.largest()

    case {length(vectors) == count, sizes} do
      {true, [size]} when is_integer(size) and size > largest and is_nil(dimensions) ->
        {:error,
         gettext(
           "This model answers with {$size} numbers for a text, and at most {$largest} are kept. Pick another model.",
           size: size,
           largest: largest
         )}

      {true, [size]} when is_integer(size) and size > 0 and dimensions in [nil, size] ->
        {:ok,
         %{
           vectors: vectors,
           tokens: non_neg(answer[:tokens]),
           cost: if(is_number(answer[:cost]), do: answer[:cost])
         }}

      _wrong ->
        Parser.dropped(embedder, :vectors)
        {:error, gettext("The embedder answered vectors of the wrong number or size.")}
    end
  end

  defp checked({:snooze, seconds}, _embedder, _count, _dimensions)
       when is_integer(seconds) and seconds > 0,
       do: {:snooze, seconds}

  defp checked({why, sentence}, _embedder, _count, _dimensions)
       when why in [:held, :error] and is_binary(sentence),
       do: {why, sentence}

  defp checked(_other, embedder, _count, _dimensions) do
    Parser.dropped(embedder, :answer)
    {:error, gettext("The embedder could not answer.")}
  end

  defp size(vector) when is_list(vector) and vector != [] do
    case Enum.all?(vector, &is_number/1) do
      true -> length(vector)
      false -> nil
    end
  end

  defp size(_vector), do: nil

  defp non_neg(tokens) when is_integer(tokens) and tokens > 0, do: tokens
  defp non_neg(_tokens), do: 0

  defp told({:ok, %{tokens: tokens, cost: cost}} = answer, start),
    do:
      {answer, %{count: start.count, tokens: tokens, cost: cost || 0},
       Map.put(start, :outcome, :ok)}

  defp told({:snooze, _seconds} = answer, start),
    do: {answer, %{count: start.count, tokens: 0, cost: 0}, Map.put(start, :outcome, :snoozed)}

  defp told({:held, _sentence} = answer, start),
    do: {answer, %{count: start.count, tokens: 0, cost: 0}, Map.put(start, :outcome, :held)}

  defp told(answer, start),
    do: {answer, %{count: start.count, tokens: 0, cost: 0}, Map.put(start, :outcome, :failed)}
end
