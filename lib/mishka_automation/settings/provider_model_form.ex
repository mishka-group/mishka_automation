# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.ProviderModelForm do
  @moduledoc """
  A model of one model provider's page (#73, #265): one gervaz form over a resource with no table,
  with two faces the page opens it with (`defaults.face`):

    * `"add"`: "Add a model of <provider> by its id", for a model the plugin does not list yet (or
      one it lists, picked from its list): the model's id (exactly as the provider writes it, 3 to
      80 letters, digits, dots, dashes, slashes or colons), the name shown to people (at most 40)
      and its prices for 1M tokens in, out, cached and written to the cache (0 to 1,000 USD,
      empty: the price the plugin lists). "Add and
      test it" adds the model and starts its conformance test on that model alone
      (`MishkaAutomation.Settings.Providers.add_model/4`); one that did not pass is tested again,
      and any other the provider has already answers "This model is already listed.";
    * `"price"`: a model's four prices in its drawer, corrected in place
      (`MishkaAutomation.Settings.Providers.price_model/4`); empty is the plugin's price again.

  A refusal is one sentence under its field, and nothing is saved. The row the form answers names
  the model's id and row id, with what was typed, which the page keeps in the form while the
  model is tested.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :provider_model
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field_order [
          :provider,
          :face,
          :model,
          :model_id,
          :name,
          :price_in,
          :price_out,
          :price_cache_read,
          :price_cache_write
        ]

        field :provider, :hidden
        field :face, :hidden
        field :model, :hidden

        field :model_id, :text do
          required true
          visible fn state -> state.defaults[:face] == "add" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Model id") end
            placeholder fn -> dgettext("mishka_gervaz", "the id the provider documents") end
            description fn -> dgettext("mishka_gervaz", "Exactly as the provider writes it.") end
            span 2
          end
        end

        field :name, :text do
          required true
          visible fn state -> state.defaults[:face] == "add" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Name shown to people") end
            placeholder fn -> dgettext("mishka_gervaz", "The new large model") end
            span 2
          end
        end

        field :price_in, :text do
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "Price for 1M tokens in") end
            description fn -> dgettext("mishka_gervaz", "USD, 0 to 1,000.") end
          end
        end

        field :price_out, :text do
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "Price for 1M tokens out") end
            description fn -> dgettext("mishka_gervaz", "USD, 0 to 1,000.") end
          end
        end

        field :price_cache_read, :text do
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "Price for 1M cached tokens in") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "USD, 0 to 1,000. Empty: the listed price, else the price for tokens in."
              )
            end
          end
        end

        field :price_cache_write, :text do
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "Price for 1M tokens written to the cache") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "USD, 0 to 1,000. Empty: the listed price. With none, an amount keeps its \"+\" when a call writes to the cache."
              )
            end
          end
        end
      end

      layout do
        columns 2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      description "Adds a model to one model provider of the site by its id and starts its conformance test, or corrects a model's prices."

      accept [
        :provider,
        :face,
        :model,
        :model_id,
        :name,
        :price_in,
        :price_out,
        :price_cache_read,
        :price_cache_write
      ]

      validate MishkaAutomation.Settings.ProviderModelForm.Prices
      manual MishkaAutomation.Settings.ProviderModelForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id
    attribute :provider, :string, public?: true, allow_nil?: false
    attribute :face, :string, public?: true, allow_nil?: false, default: "add"
    attribute :model, :string, public?: true, description: "The model whose prices are corrected."
    attribute :model_id, :string, public?: true, constraints: [max_length: 200, trim?: true]
    attribute :name, :string, public?: true, constraints: [max_length: 40, trim?: true]
    attribute :price_in, :string, public?: true, constraints: [max_length: 20, trim?: true]
    attribute :price_out, :string, public?: true, constraints: [max_length: 20, trim?: true]

    attribute :price_cache_read, :string,
      public?: true,
      constraints: [max_length: 20, trim?: true]

    attribute :price_cache_write, :string,
      public?: true,
      constraints: [max_length: 20, trim?: true]

    attribute :model_key, :string do
      public? true
      description "The row id of the model that was added or priced."
    end
  end
end

defmodule MishkaAutomation.Settings.ProviderModelForm.Prices do
  @moduledoc """
  The prices of `MishkaAutomation.Settings.ProviderModelForm`: each empty, or a number of dollars
  from 0 to 1,000 for 1M tokens.
  """
  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidAttribute

  @prices [:price_in, :price_out, :price_cache_read, :price_cache_write]

  @impl true
  def validate(changeset, _opts, _context) do
    case Enum.reject(@prices, &price?(Ash.Changeset.get_attribute(changeset, &1))) do
      [] ->
        :ok

      wrong ->
        {:error,
         Enum.map(
           wrong,
           &InvalidAttribute.exception(
             field: &1,
             message: gettext("A price from 0 to 1,000 dollars is needed.")
           )
         )}
    end
  end

  defp price?(value) when value in [nil, ""], do: true

  defp price?(value) do
    case Decimal.parse(value) do
      {price, ""} ->
        Decimal.compare(price, 0) != :lt and Decimal.compare(price, 1000) != :gt

      _other ->
        false
    end
  end
end

defmodule MishkaAutomation.Settings.ProviderModelForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Settings.ProviderModelForm` for its site
  (`MishkaAutomation.Helpers.FormSite`): `"add"` through
  `MishkaAutomation.Settings.Providers.add_model/4`, `"price"` through
  `MishkaAutomation.Settings.Providers.price_model/4`.
  """
  use Ash.Resource.ManualCreate

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Settings.Providers

  @typed [
    :model,
    :model_id,
    :name,
    :price_in,
    :price_out,
    :price_cache_read,
    :price_cache_write
  ]

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    provider = Ash.Changeset.get_attribute(changeset, :provider)
    face = Ash.Changeset.get_attribute(changeset, :face)
    typed = Map.new(@typed, &{to_string(&1), Ash.Changeset.get_attribute(changeset, &1)})

    with {:ok, site_id} <- FormSite.of(changeset.tenant, actor),
         {:ok, model} <- saved(actor, site_id, provider, face, typed) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         provider: provider,
         face: face,
         model: model.model_id,
         model_id: model.model_id,
         model_key: model.id,
         name: typed["name"],
         price_in: typed["price_in"],
         price_out: typed["price_out"],
         price_cache_read: typed["price_cache_read"],
         price_cache_write: typed["price_cache_write"]
       })}
    else
      {:error, sentence} when is_binary(sentence) ->
        {:error, InvalidAttribute.exception(field: field(face, sentence), message: sentence)}

      _refused ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp saved(actor, site_id, provider, "price", typed) do
    case Providers.find(site_id, provider) do
      %{row: %{}} = found -> Providers.price_model(actor, found, typed["model"], typed)
      _none -> {:error, :refused}
    end
  end

  defp saved(actor, site_id, provider, _add, typed),
    do: Providers.add_model(actor, site_id, provider, typed)

  # A sentence about a price stays under the price; any other under the model's id.
  defp field("price", _sentence), do: :price_in
  defp field(_add, _sentence), do: :model_id
end
