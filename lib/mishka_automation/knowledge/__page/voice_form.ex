# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.VoiceForm do
  @moduledoc """
  "Model for voice notes" in Settings, Knowledge (#316): on which of the site's model providers,
  with which of its models a recording kept in Capture is written out
  (`MishkaAutomation.Knowledge.Page.Picks`), and what a minute of it costs.

  The price list has no price for a minute of speech, so the person types it from the provider's
  page (Price for 1 minute, in dollars), and the line under it says what ten minutes cost before
  anything is turned on. Left empty, the calls are kept with no known price; a model on the site's
  own server costs nothing.

  Saving it turns the model on for the site (`MishkaAutomation.Knowledge.VoiceModel.pick/3`). Only
  a person who keeps Automation's settings of the site may save it, and a model the provider does
  not offer is refused with a sentence under Model. A model no list holds may be typed as its exact
  id (`typed/2`), as in the form of the embeddings.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Page.{Picks, VoiceForm}
  alias MishkaAutomation.Knowledge.VoiceModel
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :knowledge_voice
      end

      source do
        actions do
          create :pick
          read :read
        end

        access :update, false
      end

      fields do
        field :provider, :select do
          required true
          mode :search
          page_size 15
          options &VoiceForm.provider_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Provider") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the providers by name") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No provider of this site writes out speech")
            end

            description &VoiceForm.provider_text/1
          end
        end

        field :model, :select do
          required true
          depends_on :provider
          mode :search
          page_size 20
          options &VoiceForm.model_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Model") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the models by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No model matches. Type its exact id.") end
          end
        end

        field :price_minute, :text do
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "Price for 1 minute") end
            description &VoiceForm.price_text/1
          end
        end
      end

      hooks do
        on_validate &VoiceForm.typed/2
        before_save &VoiceForm.typed/2
      end

      presentation do
        debounce 300
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :pick do
      description "Turns the site's model for voice notes on; recordings are written out with it."
      accept [:site_id, :provider, :model, :price_minute]
      manual VoiceForm.Pick
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true

    attribute :provider, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 80]

    attribute :model, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 200]

    attribute :price_minute, :decimal, public?: true, constraints: [min: 0, max: 100]
  end

  @doc "The site's model providers that write out speech, by name; no query."
  @spec provider_options(map()) :: [{String.t(), String.t()}]
  def provider_options(state), do: Picks.providers(state, VoiceModel.parser())

  @doc "The line under Provider: what it is for, or why there is none to pick."
  @spec provider_text(map()) :: String.t()
  def provider_text(state) do
    case provider_options(state) do
      [] ->
        dgettext(
          "mishka_gervaz",
          "No model provider of this site writes out speech. In Models and providers, connect one that does: OpenAI, Groq as another provider at https://api.groq.com/openai/v1, or a Whisper server of your own."
        )

      _some ->
        dgettext("mishka_gervaz", "Its keys, its address and its limits a minute are used.")
    end
  end

  @doc "The models of the provider picked in the form that write out speech; no query."
  @spec model_options(map()) :: [{String.t(), String.t()}]
  def model_options(state), do: Picks.models(state, VoiceModel.parser())

  @doc "The line under Price for 1 minute: what ten minutes cost, or what an empty price means."
  @spec price_text(map()) :: String.t()
  def price_text(state) do
    with typed when is_binary(typed) <- FormState.value(state, :price_minute, nil),
         {price, ""} <- Decimal.parse(typed),
         true <- Decimal.gt?(price, 0) do
      dgettext("mishka_gervaz", "In dollars. A recording of 10 minutes costs about {$cost}.",
        cost: price |> Decimal.mult(10) |> Words.cost(0, 4)
      )
    else
      _none ->
        dgettext(
          "mishka_gervaz",
          "In dollars, from the provider's page: the price list has none for speech. Left empty, a model on your own server costs nothing, and any other is kept with no known price, which no budget counts."
        )
    end
  end

  @doc """
  The form's `on_validate` and `before_save` hook: an exact id typed in Model's search box becomes
  the pick (`MishkaAutomation.Knowledge.Page.Picks.typed/3`). No query.
  """
  @spec typed(map(), map()) :: map()
  def typed(params, state), do: Picks.typed(params, state, VoiceModel.parser())
end

defmodule MishkaAutomation.Knowledge.Page.VoiceForm.Pick do
  @moduledoc """
  Saves `MishkaAutomation.Knowledge.Page.VoiceForm` through
  `MishkaAutomation.Knowledge.VoiceModel.pick/3`, for the site of the person on the page
  (`MishkaAutomation.Helpers.FormSite`); a refusal is a sentence under Model.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Knowledge.VoiceModel

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    picked =
      Map.new([:provider, :model, :price_minute], &{&1, Changeset.get_attribute(changeset, &1)})

    with {:ok, site_id} when is_binary(site_id) <-
           FormSite.of(Changeset.get_attribute(changeset, :site_id), actor),
         :ok <-
           VoiceModel.pick(actor, site_id, %{
             "provider" => picked.provider,
             "model" => picked.model,
             "price_minute" => picked.price_minute
           }) do
      {:ok,
       struct(changeset.resource, Map.merge(picked, %{id: Ash.UUID.generate(), site_id: site_id}))}
    else
      {:error, sentence} when is_binary(sentence) ->
        {:error, Ash.Error.Changes.InvalidAttribute.exception(field: :model, message: sentence)}

      _refused ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}
end
