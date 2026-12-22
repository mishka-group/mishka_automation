# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.RerankerForm do
  @moduledoc """
  "Reranker" in Settings, Knowledge (#243): which installed reranker
  (`MishkaAutomation.Knowledge.Reranker`, `"knowledge:rerankers"`) orders the best hits of a
  search again, on which of the site's model providers, with which of its models; or a model of
  its own, with a site connection when it takes one (`MishkaAutomation.Knowledge.Page.Picks`).

  Saving it turns the reranker on for the site (`MishkaAutomation.Knowledge.Reranker.pick/3`,
  kept in the site's settings), and the site's eval suite runs again so its numbers show what it
  adds. Only a person who keeps Automation's settings of the site may save it; a reranker that is
  not installed, or a model it does not offer, is refused with a sentence under Model.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Page.{Picks, RerankerForm}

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

        field :provider, :select do
          mode :search
          page_size 15
          visible &RerankerForm.provides?/1
          options &RerankerForm.provider_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Provider") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the providers by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No provider of this site can rerank") end
            description &RerankerForm.provider_text/1
          end
        end

        field :model, :select do
          required true
          depends_on :provider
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
          visible &RerankerForm.connects?/1
          options &Picks.connections/1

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
      accept [:site_id, :reranker, :provider, :model, :connection]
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

    attribute :provider, :string, public?: true, constraints: [max_length: 80]
    attribute :connection, :string, public?: true, constraints: [max_length: 80]
  end

  @doc "The installed rerankers, by their label."
  @spec reranker_options(map()) :: [{String.t(), String.t()}]
  def reranker_options(_state), do: Picks.plugins(:knowledge_rerankers)

  @doc "Whether the picked reranker works through the site's model providers."
  @spec provides?(map()) :: boolean()
  def provides?(state), do: state |> reranker() |> then(&(&1 != nil and Picks.provides?(&1)))

  @doc "Whether the picked reranker's settings name a connection."
  @spec connects?(map()) :: boolean()
  def connects?(state), do: state |> reranker() |> then(&(&1 != nil and Picks.connects?(&1)))

  @doc "The site's model providers the picked reranker can rerank with, by name; no query."
  @spec provider_options(map()) :: [{String.t(), String.t()}]
  def provider_options(state), do: Picks.providers(state, reranker(state))

  @doc "The line under Provider: what it is for, or why there is none to pick."
  @spec provider_text(map()) :: String.t()
  def provider_text(state) do
    case provider_options(state) do
      [] ->
        dgettext(
          "mishka_gervaz",
          "No model provider of this site can rerank. In Models and providers, add Cohere as another provider at https://api.cohere.ai/compatibility/v1."
        )

      _some ->
        dgettext("mishka_gervaz", "Its keys, its address and its limits a minute are used.")
    end
  end

  @doc """
  The models of the provider picked in the form, or the reranker's own when it works through none,
  by their label and id; no query.
  """
  @spec model_options(map()) :: [{String.t(), String.t()}]
  def model_options(state), do: Picks.models(state, reranker(state))

  defp reranker(state), do: Picks.picked(state, :reranker, :knowledge_rerankers)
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
  alias MishkaAutomation.Knowledge.Page.Picks
  alias MishkaAutomation.Knowledge.Reranker

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    attrs = %{
      "reranker" => Changeset.get_attribute(changeset, :reranker),
      "model" => Changeset.get_attribute(changeset, :model),
      "settings" => settings(changeset)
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
         provider: Changeset.get_attribute(changeset, :provider),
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

  defp settings(changeset) do
    case Reranker.fetch(Changeset.get_attribute(changeset, :reranker)) do
      {:ok, module} ->
        Picks.settings(
          module,
          Changeset.get_attribute(changeset, :provider),
          Changeset.get_attribute(changeset, :connection)
        )

      :error ->
        %{}
    end
  end
end
