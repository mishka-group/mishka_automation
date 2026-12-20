# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.EmbeddingForm do
  @moduledoc """
  "Model for embeddings" in Settings, Knowledge (#236, the drawer of the built-in system on the
  design board Knowledge opens it): which installed embedder
  (`MishkaAutomation.Knowledge.Embedder`, `"knowledge:embedders"`), which of its models, and the
  site connection that holds the provider's key (the embedder's own settings, a name, never a
  secret).

  Saving it starts nothing: it answers what a start would embed and cost
  (`MishkaAutomation.Knowledge.Embedding.estimate/4`, as `estimate`: the site's pieces, their
  tokens, the cost in dollars when the model's price is known, its size and whether that size is
  searched through an index), so a person sees it before they press Start
  (`MishkaAutomation.KnowledgeSpace :start`). Only a person who keeps Automation's settings of the
  site may ask; anyone else is refused and nothing is read.

  The models are the embedder's own (`models/1`), searched by name, a page at a time. A model may
  also be typed as its exact id (`openai:text-embedding-3-small`, or a local model such as
  `ollama:<name>`, which no list holds): the form's `on_validate` and `before_save` hooks
  (`typed/2`) put a typed id the embedder knows (`MishkaAutomation.Knowledge.Embedder.model/3`)
  into Model, so it counts as the pick and See what it costs may ask. Typed text that is not an
  id only narrows the list.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Embedder
  alias MishkaAutomation.Knowledge.Page.EmbeddingForm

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

        field :model, :select do
          required true
          mode :search
          page_size 20
          options &EmbeddingForm.model_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Model") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the models by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No model of this embedder matches") end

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
          options &EmbeddingForm.connection_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Connection") end
            placeholder fn -> dgettext("mishka_gervaz", "The connection that holds the key") end
            empty_text fn -> dgettext("mishka_gervaz", "This site has no connection") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Its secret is the provider's key; it stays in the connection. A local model needs none."
              )
            end
          end
        end
      end

      hooks do
        on_validate &EmbeddingForm.typed/2
        before_save &EmbeddingForm.typed/2
      end

      groups do
        group :model do
          fields [:embedder, :model, :connection]
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :estimate do
      description "What starting the site's embeddings on this model would embed and cost; nothing is kept."
      accept [:site_id, :embedder, :model, :connection]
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

    attribute :connection, :string, public?: true, constraints: [max_length: 80]
    attribute :settings, :map, public?: true
    attribute :estimate, :map, public?: true
  end

  @doc "The installed embedders, by their label."
  @spec embedder_options(map()) :: [{String.t(), String.t()}]
  def embedder_options(_state),
    do:
      for(
        module <- MishkaAutomation.Plugins.all(:knowledge_embedders),
        do: {module.info().label, module.info().key}
      )

  @doc """
  The models the embedder picked in the form offers (the first embedder's before one is picked),
  by their label and id; read from the embedder's own list, no query.
  """
  @spec model_options(map()) :: [{String.t(), String.t()}]
  def model_options(state) do
    first = state |> embedder_options() |> List.first({nil, nil}) |> elem(1)

    with key when is_binary(key) <- MishkaAutomationWeb.FormState.value(state, :embedder, first),
         {:ok, module} <- Embedder.fetch(key) do
      module.models(%{}) |> Enum.map(&{model_label(&1), &1.id})
    else
      _none -> []
    end
  end

  @doc """
  The form's `on_validate` and `before_save` hook: the text typed in Model's search box
  (`_search_model`) becomes Model when the picked embedder knows it as a model id, so an exact id
  counts as the pick; anything else leaves the params as they came. No query.
  """
  @spec typed(map(), map()) :: map()
  def typed(%{"_search_model" => typed} = params, state) when is_binary(typed) do
    values = Map.get(params, "form", %{})
    id = String.trim(typed)
    first = state |> embedder_options() |> List.first({nil, nil}) |> elem(1)
    key = values["embedder"] || MishkaAutomationWeb.FormState.value(state, :embedder, first)

    with true <- id != "",
         {:ok, module} <- Embedder.fetch(key),
         {:ok, _model} <- Embedder.model(module, %{}, id) do
      Map.put(params, "form", Map.put(values, "model", id))
    else
      _not_an_id -> params
    end
  end

  def typed(params, _state), do: params

  @doc "A model's choice: its label and its id, as two providers may offer one label."
  @spec model_label(map()) :: String.t()
  def model_label(%{label: label, id: id}) when is_binary(label) and label != id,
    do: "#{label} (#{id})"

  def model_label(%{id: id}), do: id

  @doc "The site's connections that send a key, by name."
  @spec connection_options(map()) :: [{String.t(), String.t()}]
  def connection_options(state),
    do: MishkaAutomationWeb.Settings.ChannelCells.connection_options(state)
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
         connection: Changeset.get_attribute(changeset, :connection),
         settings: settings,
         estimate: estimate
       })}
    else
      {:error, sentence} when is_binary(sentence) -> refused(:model, sentence)
      _refused -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp settings(changeset) do
    with {:ok, embedder} <- fetch(Changeset.get_attribute(changeset, :embedder)) do
      Embedder.settings(embedder, connection(Changeset.get_attribute(changeset, :connection)))
    end
  end

  defp fetch(key) do
    case Embedder.fetch(key) do
      {:ok, embedder} -> {:ok, embedder}
      :error -> {:error, gettext("No installed plugin embeds this way.")}
    end
  end

  defp connection(nil), do: %{}
  defp connection(""), do: %{}
  defp connection(name), do: %{"connection" => name}

  defp refused(field, sentence),
    do: {:error, Ash.Error.Changes.InvalidAttribute.exception(field: field, message: sentence)}
end
