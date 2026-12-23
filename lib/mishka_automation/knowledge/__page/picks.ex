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

  alias MishkaAutomation.Plugins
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
    do: Code.ensure_loaded?(module) and function_exported?(module, :offers, 1)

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
