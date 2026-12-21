# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ProviderCatalogModel do
  @moduledoc """
  Offers, in "Add a model" on a provider's page (#265), the models its plugin lists that the
  provider has no row of yet: a search by id or name and 20 rows at a time, its current models (the newest
  of each family) first. A provider's first key adds only its current models, so the rest wait
  here; "Add and test it" on a row (`provider_catalog_add`, `%{"id" => model_id}`) adds it and
  tests that model alone.

  It keeps nothing: its read (`Ash.DataLayer.Simple`) takes its rows from
  `MishkaAutomation.Settings.Providers.catalog_of/3` in the LiveView's own process (gervaz's
  `read_in_process`): one query of the provider and its models' ids, the list itself from the
  plugin in memory. The page reads the table again when a model is added.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    primary_read_warning?: false

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Settings.CatalogCells

  mishka_gervaz do
    table do
      identity do
        name :provider_catalog_models
        route "/admin/dashboard/automation/settings/providers"
        stream_name :provider_catalog_models
      end

      source do
        read_in_process true

        actions do
          read :read
          get :read
          destroy :read
        end
      end

      columns do
        default_sort position: :asc

        column :name do
          static true
          requires [:id, :name, :current]
          label fn -> dgettext("mishka_gervaz", "Model") end
          render &CatalogCells.name/1

          ui do
            width "minmax(0,1.6fr)"
          end
        end

        column :price do
          static true
          requires [:price_in, :price_out]
          label fn -> dgettext("mishka_gervaz", "Price for 1M tokens") end
          render &CatalogCells.price/1

          ui do
            width "160px"
          end
        end
      end

      filters do
        filter :provider, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :provider, value) end
        end

        filter :q, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :q, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the models it lists…") end
          end
        end
      end

      row_actions do
        action :add do
          type :event
          event "provider_catalog_add"

          ui do
            label fn -> dgettext("mishka_gervaz", "Add and test it") end
            icon "plus"
          end
        end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50

        ui do
          show_total false
        end
      end

      empty_state message:
                    dgettext_noop("mishka_gervaz", "Every model its plugin lists is added."),
                  filtered_message: dgettext_noop("mishka_gervaz", "No model matches"),
                  icon: "spark"

      error_state message: dgettext_noop("mishka_gervaz", "Its models could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      url_sync do
        enabled false
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "The models a provider's plugin lists that the provider has not added yet, with a search."
      primary? true
      argument :provider, :string
      argument :q, :string

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: 20,
                 max_page_size: 50

      prepare fn query, context ->
        rows =
          (context.actor && context.actor.site_id)
          |> MishkaAutomation.Settings.Providers.catalog_of(
            Ash.Query.get_argument(query, :provider),
            Ash.Query.get_argument(query, :q)
          )
          |> Enum.with_index()
          |> Enum.map(fn {row, index} ->
            struct(__MODULE__, %{
              id: row.id,
              name: row.name,
              price_in: row.price_in,
              price_out: row.price_out,
              current: row.current?,
              position: index
            })
          end)

        Ash.DataLayer.Simple.set_data(query, rows)
      end
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :name, :string, public?: true
    attribute :price_in, :term, public?: true
    attribute :price_out, :term, public?: true
    attribute :current, :boolean, public?: true
    attribute :position, :integer, public?: true
  end
end
