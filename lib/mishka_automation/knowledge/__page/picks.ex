# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.Picks do
  @moduledoc """
  What the forms of Settings, Knowledge offer (`MishkaAutomation.Knowledge.Page.EmbeddingForm`,
  `MishkaAutomation.Knowledge.Page.RerankerForm` and `MishkaAutomation.Knowledge.Page.VoiceForm`): which plugin does the work, on which of the
  site's model providers, with which of its models, and with which connection.

  A plugin (an embedder, a reranker or a parser of recordings) is asked for what its settings hold:

    * one that answers `offers/1` works through the site's model providers: the form asks for a
      provider first, then for one of its models. `offers/2` here reads them once, when the part is
      read, and the page hands them to the form in `defaults.offers`, so a draw makes no query;
    * one whose settings have a `connection` field is asked for one of the site's connections;
    * any other offers its own `models/1`.
  """

  alias MishkaAutomation.Knowledge.Embedder
  alias MishkaAutomation.{KnowledgeVector, Plugins}
  alias MishkaAutomationWeb.{FormState, Pickers}

  @doc """
  Asks each plugin of `kind` that has `offers/1` once, by the plugin's key, so the forms draw from
  the answer: two queries a plugin, and none without a site.
  """
  @spec offers(atom(), String.t() | nil) :: %{String.t() => [map()]}
  def offers(_kind, nil), do: %{}

  def offers(kind, site_id) do
    for module <- Plugins.all(kind),
        provides?(module),
        into: %{},
        do: {Plugins.key(module), module.offers(site_id)}
  end

  @doc "Whether `module` works through the site's model providers (it answers `offers/1`)."
  @spec provides?(module()) :: boolean()
  def provides?(module),
    do: answers?(module, :offers, 1)

  defp answers?(module, name, arity),
    do: Code.ensure_loaded?(module) and function_exported?(module, name, arity)

  @doc """
  The connected providers of `site_id` that no embedder can use (`c:MishkaAutomation.Knowledge.Embedder.without/1`),
  for a form that offers none.
  """
  @spec without(String.t()) :: [Embedder.without()]
  def without(site_id) do
    for module <- Plugins.all(:knowledge_embedders),
        answers?(module, :without, 1),
        provider <- module.without(site_id),
        uniq: true,
        do: provider
  end

  @doc """
  Of `offers` (`offers/2` of the embedders), `{plugin, slug}` of each provider that takes any model
  and names none here: its plugin is asked for the provider's own list (`listed/3`).
  """
  @spec unlisted(%{String.t() => [map()]}) :: [{String.t(), String.t()}]
  def unlisted(offers) do
    for {plugin, list} <- offers,
        {:ok, module} <- [Embedder.fetch(plugin)],
        answers?(module, :listed, 2),
        %{any?: true, models: [], key: slug} <- list,
        do: {plugin, slug}
  end

  @doc "Asks the embedder `plugin` for what the provider `slug` itself names (`unlisted/1`), over the network."
  @spec listed(String.t(), String.t(), String.t()) ::
          {:ok, [map()]} | {:error, String.t()} | :error
  def listed(plugin, site_id, slug) do
    with {:ok, module} <- Embedder.fetch(plugin), do: module.listed(site_id, slug)
  end

  @doc "Puts the models each provider's own list named (`listed`, by `{plugin, slug}`) into `offers`."
  @spec with_listed(%{String.t() => [map()]}, %{{String.t(), String.t()} => [map()]}) :: %{
          String.t() => [map()]
        }
  def with_listed(offers, listed) do
    Map.new(offers, fn {plugin, list} -> {plugin, Enum.map(list, &named(&1, plugin, listed))} end)
  end

  defp named(%{any?: true, models: [], key: slug} = offer, plugin, listed),
    do: %{offer | models: Map.get(listed, {plugin, slug}, [])}

  defp named(offer, _plugin, _listed), do: offer

  @doc "Whether the settings of `module` name a connection of the site."
  @spec connects?(module()) :: boolean()
  def connects?(module) do
    case module.info().settings do
      nil -> false
      settings -> settings.keys(:connection)
    end
  end

  @doc "Reads `field` of the form in `state`; with nothing picked yet, the first installed counts."
  @spec picked(map(), atom(), atom()) :: module() | nil
  def picked(state, field, kind) do
    first = kind |> Plugins.all() |> List.first()

    case Plugins.fetch(kind, FormState.value(state, field, first && Plugins.key(first))) do
      {:ok, module} -> module
      :error -> nil
    end
  end

  @doc "Options for the select of a form: one per installed plugin of `kind`, label and key."
  @spec plugins(atom()) :: [{String.t(), String.t()}]
  def plugins(kind),
    do: for(module <- Plugins.all(kind), do: {module.info().label, module.info().key})

  @doc "Options for Provider, name and slug: read from `defaults.offers`, so a draw costs no query."
  @spec providers(map(), module() | nil) :: [{String.t(), String.t()}]
  def providers(state, module),
    do: for(offer <- offered(state, module), do: {offer.label, offer.key})

  @doc """
  The models the plugin `module` offers in the form of `state`, by their label: the picked
  provider's when it works through one, else its own.
  """
  @spec models(map(), module() | nil) :: [{String.t(), String.t()}]
  def models(_state, nil), do: []

  def models(state, module) do
    models =
      case {provides?(module), offer(state, module)} do
        {true, nil} -> []
        {true, offer} -> offer.models
        {false, _none} -> module.models(%{site_id: Pickers.site_id(state), settings: %{}})
      end

    Enum.map(models, &{label(&1), &1.id})
  end

  @doc """
  Whether `id`, typed in Model, names a model of `module` in the form of `state` with the posted
  `values`: one it lists, or any id on a provider that takes one. No query.
  """
  @spec names?(map(), module(), map(), String.t()) :: boolean()
  def names?(state, module, values, id) do
    slug = values["provider"]

    case {provides?(module), offer(state, module, slug)} do
      {true, nil} -> false
      {true, %{any?: true}} -> String.length(id) >= 3
      {true, %{models: models}} -> Enum.any?(models, &(&1.id == id))
      {false, _none} -> state |> models(module) |> Enum.any?(&(elem(&1, 1) == id))
    end
  end

  @doc """
  What the forms' `on_validate` and `before_save` hooks do for the plugin `module`: the text typed in
  Model's search box (`_search_model`) becomes Model when it names a model of the picked provider or
  of the plugin (`names?/4`), so an exact id counts as the pick; anything else leaves the params as
  they came. No query.
  """
  @spec typed(map(), map(), module() | nil) :: map()
  def typed(%{"_search_model" => typed} = params, state, module)
      when is_binary(typed) and not is_nil(module) do
    values = Map.get(params, "form", %{})
    id = String.trim(typed)

    case id != "" and names?(state, module, values, id) do
      true -> Map.put(params, "form", Map.put(values, "model", id))
      false -> params
    end
  end

  def typed(params, _state, _module), do: params

  @doc """
  What a form's `before_save` hook does after `typed/3`: `price_in` and `context` are what the list
  of the picked provider, one that takes any model, says of the picked one, or nothing, and `dimensions` is the size to ask of it when
  its own is larger than Knowledge keeps (`MishkaAutomation.KnowledgeVector.asked_size/1`). They are the page's own, whatever the
  browser sent. No query.
  """
  @spec known(map(), map(), module() | nil) :: map()
  def known(%{"form" => %{} = values} = params, state, module) do
    model =
      case module && offer(state, module, values["provider"]) do
        %{any?: true, models: models} -> Enum.find(models, %{}, &(&1.id == values["model"]))
        _none -> %{}
      end

    known = %{
      "price_in" => model[:price_in],
      "context" => model[:context],
      "dimensions" => KnowledgeVector.asked_size(model[:dimensions])
    }

    %{params | "form" => Map.merge(values, known)}
  end

  def known(params, _state, _module), do: params

  @doc "Keeps of `provider` and `connection` only what `module` works with, so no stale pick is saved."
  @spec settings(module(), String.t() | nil, String.t() | nil) :: map()
  def settings(module, provider, connection) do
    [
      {provides?(module), "provider", provider},
      {connects?(module), "connection", connection}
    ]
    |> Enum.filter(fn {takes?, _key, value} -> takes? and value not in [nil, ""] end)
    |> Map.new(fn {_takes?, key, value} -> {key, value} end)
  end

  @doc "Options for Connection, for a plugin whose settings hold one: one query when it is searched."
  @spec connections(map()) :: [{String.t(), String.t()}]
  def connections(state), do: MishkaAutomationWeb.Settings.ChannelCells.connection_options(state)

  defp offered(_state, nil), do: []

  defp offered(state, module),
    do: (Map.get(state.defaults || %{}, :offers) || %{}) |> Map.get(Plugins.key(module), [])

  defp offer(state, module, slug \\ nil) do
    slug = if slug in [nil, ""], do: FormState.value(state, :provider, nil), else: slug
    state |> offered(module) |> Enum.find(&(&1.key == slug))
  end

  # Two models of one list may share a label, so the id stands beside it.
  defp label(model) do
    case model[:label] || model[:name] do
      name when is_binary(name) and name != model.id -> "#{name} (#{model.id})"
      _none -> model.id
    end
  end
end
