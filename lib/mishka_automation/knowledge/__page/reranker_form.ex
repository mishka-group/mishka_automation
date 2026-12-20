# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.RerankerForm do
  @moduledoc """
  "Reranker" in Settings, Knowledge (#243): which installed reranker
  (`MishkaAutomation.Knowledge.Reranker`, `"knowledge:rerankers"`) orders the best hits of a
  search again, which of its models, and the site connection that holds the provider's key.

  Saving it turns the reranker on for the site (`MishkaAutomation.Knowledge.Reranker.pick/3`,
  kept in the site's settings), and the site's eval suite runs again so its numbers show what it
  adds. Only a person who keeps Automation's settings of the site may save it; a reranker that is
  not installed, or a model it does not offer, is refused with a sentence under Model.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Page.RerankerForm

  mishka_gervaz do
    form do
      identity do
        name :knowledge_reranker
      end

      source do
        actions do
          create :pick
          read :read
        end

        access :update, false
      end

      fields do
        field :reranker, :select do
          required true
          options &RerankerForm.reranker_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Reranks with") end
          end
        end

        field :model, :select do
          required true
          mode :search
          page_size 20
          options &RerankerForm.model_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Model") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the models by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No model of this reranker matches") end
          end
        end

        field :connection, :select do
          mode :search
          page_size 15
          options &MishkaAutomation.Knowledge.Page.EmbeddingForm.connection_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Connection") end
            placeholder fn -> dgettext("mishka_gervaz", "The connection that holds the key") end
            empty_text fn -> dgettext("mishka_gervaz", "This site has no connection") end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :pick do
      description "Turns the site's reranker on with this model; the eval suite runs again."
      accept [:site_id, :reranker, :model, :connection]
      manual RerankerForm.Pick
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true

    attribute :reranker, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 120]

    attribute :model, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 200]

    attribute :connection, :string, public?: true, constraints: [max_length: 80]
  end

  @doc "The installed rerankers, by their label."
  @spec reranker_options(map()) :: [{String.t(), String.t()}]
  def reranker_options(_state),
    do:
      for(
        module <- MishkaAutomation.Plugins.all(:knowledge_rerankers),
        do: {module.info().label, module.info().key}
      )

  @doc "The models the reranker picked in the form offers, by their label and id; no query."
  @spec model_options(map()) :: [{String.t(), String.t()}]
  def model_options(state) do
    first = state |> reranker_options() |> List.first({nil, nil}) |> elem(1)

    with key when is_binary(key) <- MishkaAutomationWeb.FormState.value(state, :reranker, first),
         {:ok, module} <- MishkaAutomation.Knowledge.Reranker.fetch(key) do
      module.models(%{})
      |> Enum.map(&{MishkaAutomation.Knowledge.Page.EmbeddingForm.model_label(&1), &1.id})
    else
      _none -> []
    end
  end
end

defmodule MishkaAutomation.Knowledge.Page.RerankerForm.Pick do
  @moduledoc """
  Saves `MishkaAutomation.Knowledge.Page.RerankerForm` through
  `MishkaAutomation.Knowledge.Reranker.pick/3`, for the site of the person on the page
  (`MishkaAutomation.Helpers.FormSite`); a refusal is a sentence under Model.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Knowledge.Reranker

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    attrs = %{
      "reranker" => Changeset.get_attribute(changeset, :reranker),
      "model" => Changeset.get_attribute(changeset, :model),
      "settings" => connection(Changeset.get_attribute(changeset, :connection))
    }

    with {:ok, site_id} when is_binary(site_id) <-
           FormSite.of(Changeset.get_attribute(changeset, :site_id), actor),
         :ok <- Reranker.pick(actor, site_id, attrs) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         site_id: site_id,
         reranker: attrs["reranker"],
         model: attrs["model"],
         connection: Changeset.get_attribute(changeset, :connection)
       })}
    else
      {:error, sentence} when is_binary(sentence) ->
        {:error, Ash.Error.Changes.InvalidAttribute.exception(field: :model, message: sentence)}

      _refused ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp connection(nil), do: %{}
  defp connection(""), do: %{}
  defp connection(name), do: %{"connection" => name}
end
