# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.EmbeddingForm do
  @moduledoc """
  "Model for embeddings" in Settings, Knowledge (#236, the drawer of the built-in system on the
  design board Knowledge opens it): which installed embedder
  (`MishkaAutomation.Knowledge.Embedder`, `"knowledge:embedders"`), and what its settings hold
  (`MishkaAutomation.Knowledge.Page.Picks`): one of the site's model providers that can embed, then
  one of its models; or a model of its own, with a site connection when it takes one (a name, never
  a secret). When no provider of the site can embed, Provider says so and what to connect.

  Saving it starts nothing: it answers what a start would embed and cost
  (`MishkaAutomation.Knowledge.Embedding.estimate/4`, as `estimate`: the site's pieces, their
  tokens, the cost in dollars when the model's price is known, its size and whether that size is
  searched through an index), so a person sees it before they press Start
  (`MishkaAutomation.KnowledgeSpace :start`). Only a person who keeps Automation's settings of the
  site may ask; anyone else is refused and nothing is read.

  The page hands the form the providers and their models in `defaults.offers`, so typing in it makes
  no query. A provider that takes any model and names none here (OpenCode Go, a model on your server) is
  asked for its own list once, in the background, when the page opens; its models then come with
  their price and context, which are kept with the pick (`price_in`, `context`, and `dimensions` for one whose vectors are too large). The models are searched by name, a page at a time. One may also be typed as its exact id
  (`text-embedding-3-small`, or on a server of the site any name it serves, `nomic-embed-text`, which
  no list holds): the form's `on_validate` and `before_save` hooks (`typed/2`) put a typed id the
  picked provider takes into Model, so it counts as the pick and See what it costs may ask. Typed
  text that is not an id only narrows the list.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Page.{EmbeddingForm, Picks}

  mishka_gervaz do
    form do
      identity do
        name :knowledge_embedding
      end

      source do
        actions do
          create :estimate
          read :read
        end

        access :update, false
      end

      fields do
        field :embedder, :select do
          required true
          options &EmbeddingForm.embedder_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Embeds with") end
          end
        end

        field :provider, :select do
          mode :search
          page_size 15
          visible &EmbeddingForm.provides?/1
          options &EmbeddingForm.provider_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Provider") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the providers by name") end

            empty_text fn ->
              dgettext(
                "mishka_gervaz",
                "None that can embed. Some providers, such as Anthropic, have no model for it."
              )
            end

            description &EmbeddingForm.provider_text/1
          end
        end

        field :model, :select do
          required true
          depends_on :provider
          mode :search
          page_size 20
          options &EmbeddingForm.model_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Model") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the models by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No model matches. Type its exact id.") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A bigger model finds closer meanings and costs more. Changing it later embeds every note again, in the background, while search goes on."
              )
            end
          end
        end

        field :connection, :select do
          mode :search
          page_size 15
          visible &EmbeddingForm.connects?/1
          options &EmbeddingForm.connection_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Connection") end
            placeholder fn -> dgettext("mishka_gervaz", "The connection that holds the key") end
            empty_text fn -> dgettext("mishka_gervaz", "This site has no connection") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Its secret is the service's key; it stays in the connection."
              )
            end
          end
        end
      end

      hooks do
        on_validate &EmbeddingForm.typed/2
        before_save &EmbeddingForm.picked/2
      end

      groups do
        group :model do
          fields [:embedder, :provider, :model, :connection]
        end
      end

      presentation do
        debounce 300
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :estimate do
      description "What starting the site's embeddings on this model would embed and cost; nothing is kept."

      accept [
        :site_id,
        :embedder,
        :provider,
        :model,
        :connection,
        :price_in,
        :context,
        :dimensions
      ]

      manual EmbeddingForm.Estimate
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true

    attribute :embedder, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 120]

    attribute :model, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 200]

    attribute :provider, :string, public?: true, constraints: [max_length: 80]
    attribute :connection, :string, public?: true, constraints: [max_length: 80]

    attribute :price_in, :float do
      public? true
      constraints min: 0
      description "Its price in dollars for a million tokens, when its provider's list says one."
    end

    attribute :context, :integer do
      public? true
      constraints min: 1
      description "The tokens of one text it takes, when its provider's list says them."
    end

    attribute :dimensions, :integer do
      public? true
      constraints min: 1
      description "The size to ask of a model whose own vectors are larger than Knowledge keeps."
    end

    attribute :settings, :map, public?: true
    attribute :estimate, :map, public?: true
  end

  @doc "The installed embedders, by their label."
  @spec embedder_options(map()) :: [{String.t(), String.t()}]
  def embedder_options(_state), do: Picks.plugins(:knowledge_embedders)

  @doc "Whether the picked embedder works through the site's model providers."
  @spec provides?(map()) :: boolean()
  def provides?(state), do: state |> embedder() |> then(&(&1 != nil and Picks.provides?(&1)))

  @doc "Whether the picked embedder's settings name a connection."
  @spec connects?(map()) :: boolean()
  def connects?(state), do: state |> embedder() |> then(&(&1 != nil and Picks.connects?(&1)))

  @doc "The site's model providers the picked embedder can embed with, by name; no query."
  @spec provider_options(map()) :: [{String.t(), String.t()}]
  def provider_options(state), do: Picks.providers(state, embedder(state))

  @doc "The line under Provider: what it is for, or why there is none to pick."
  @spec provider_text(map()) :: String.t()
  def provider_text(state) do
    case provider_options(state) do
      [] ->
        dgettext(
          "mishka_gervaz",
          "No model provider of this site can embed. In Models and providers, connect one that can: OpenAI, Google or a model on your server."
        )

      _some ->
        dgettext("mishka_gervaz", "Its keys, its address and its limits a minute are used.")
    end
  end

  @doc """
  The models of the provider picked in the form, or the embedder's own when it works through none,
  by their label and id; no query.
  """
  @spec model_options(map()) :: [{String.t(), String.t()}]
  def model_options(state), do: Picks.models(state, embedder(state))

  @doc """
  The form's `on_validate` and `before_save` hook: an exact id typed in Model's search box becomes the
  pick (`MishkaAutomation.Knowledge.Page.Picks.typed/3`). No query.
  """
  @spec typed(map(), map()) :: map()
  def typed(params, state),
    do: Picks.typed(params, state, params |> Map.get("form", %{}) |> posted(state))

  @doc """
  Run before a save: `typed/2`, then the price, the context and the size the page knows of the picked
  model are put in (`MishkaAutomation.Knowledge.Page.Picks.known/3`), over what the browser sent. No query.
  """
  @spec picked(map(), map()) :: map()
  def picked(params, state) do
    params = typed(params, state)
    Picks.known(params, state, params |> Map.get("form", %{}) |> posted(state))
  end

  defp posted(%{"embedder" => key}, _state) when is_binary(key) and key != "" do
    case MishkaAutomation.Knowledge.Embedder.fetch(key) do
      {:ok, module} -> module
      :error -> nil
    end
  end

  defp posted(_values, state), do: embedder(state)

  defp embedder(state), do: Picks.picked(state, :embedder, :knowledge_embedders)

  @doc "The site's connections that send a key, by name."
  @spec connection_options(map()) :: [{String.t(), String.t()}]
  def connection_options(state), do: Picks.connections(state)
end

defmodule MishkaAutomation.Knowledge.Page.EmbeddingForm.Estimate do
  @moduledoc """
  Answers `MishkaAutomation.Knowledge.Page.EmbeddingForm` with what a start would embed and cost
  (`MishkaAutomation.Knowledge.Embedding.estimate/4`), for a person who keeps Automation's
  settings of the site (`MishkaAutomation.Helpers.FormSite`); anyone else is refused. Nothing is
  kept.
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Knowledge.{Embedder, Embedding}
  alias MishkaAutomation.Knowledge.Page.Picks
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @writers ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    with {:ok, site_id} when is_binary(site_id) <-
           FormSite.of(Changeset.get_attribute(changeset, :site_id), actor),
         true <- AccessPermissions.match?(actor, %{}, permissions: @writers),
         {:ok, settings} <- settings(changeset),
         {:ok, estimate} <-
           Embedding.estimate(
             site_id,
             Changeset.get_attribute(changeset, :embedder),
             Changeset.get_attribute(changeset, :model),
             settings
           ) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         site_id: site_id,
         embedder: Changeset.get_attribute(changeset, :embedder),
         model: Changeset.get_attribute(changeset, :model),
         provider: Changeset.get_attribute(changeset, :provider),
         connection: Changeset.get_attribute(changeset, :connection),
         settings: settings,
         estimate: estimate
       })}
    else
      {:error, field, sentence} -> refused(field, sentence)
      {:error, sentence} when is_binary(sentence) -> refused(:model, sentence)
      _refused -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp settings(changeset) do
    provider = Changeset.get_attribute(changeset, :provider)

    with {:ok, embedder} <- fetch(Changeset.get_attribute(changeset, :embedder)),
         :ok <- provided(embedder, provider) do
      connection = Changeset.get_attribute(changeset, :connection)

      Embedder.settings(
        embedder,
        embedder
        |> Picks.settings(provider, connection)
        |> Map.merge(listed(changeset))
      )
    end
  end

  defp listed(changeset) do
    for {field, value} <- Map.take(changeset.attributes, [:price_in, :context, :dimensions]),
        not is_nil(value),
        into: %{},
        do: {to_string(field), value}
  end

  defp provided(embedder, provider) do
    case Picks.provides?(embedder) and provider in [nil, ""] do
      true -> {:error, :provider, gettext("Pick one of this site's model providers.")}
      false -> :ok
    end
  end

  defp fetch(key) do
    case Embedder.fetch(key) do
      {:ok, embedder} -> {:ok, embedder}
      :error -> {:error, gettext("No installed plugin embeds this way.")}
    end
  end

  defp refused(field, sentence),
    do: {:error, Ash.Error.Changes.InvalidAttribute.exception(field: field, message: sentence)}
end
