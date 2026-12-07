# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.ConnectionAdmin do
  @moduledoc """
  The gervaz table and form of `MishkaAutomation.Connection`, drawn by the Connections part of the
  Settings page (`MishkaAutomationWeb.Settings.Connections`).

  ## The table

  One row per connection of the site, or of every site for a master on All sites (`:master_read`,
  each row with its site's chip), newest first: its name with what it is for, its kind,
  "sealed ••••" (the secret is never shown), when it was last used and its health. A search on the
  name or the kind, and the switch All / Needs a look (refused, ending within 7 days, ended) /
  Paused with their counts. An empty list says "No connection yet. New connection makes one.",
  pointing at the card's New connection button, or "No connection matches." while a filter or
  search is set. Each row has Open, which the part answers with the edit window. Rows
  follow `automation:connection[:<site_id>]:created|updated|destroyed`.

  ## The form

  "New connection" and its edit, through the site's actions or, for a master on All sites, the
  master's (`:master_create`, `:master_update`, `:master_get`): a master's Site field (on create
  only, whatever number of sites there is), Name, What it is for, How does it sign in? (one card per
  `MishkaAutomation.ConnectionKind`), what the chosen kind keeps beside its secret (drawn from the
  kind's settings), Where it may be sent (a kind that is sent), Secret, It ends, and on an edit
  Paused. The secret is a password field that never shows what it holds; left empty on an edit it
  keeps the saved one.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomationWeb.Settings.ConnectionCells

  mishka_gervaz do
    table do
      identity do
        name :connections
        route "/admin/dashboard/automation/settings"
        stream_name :connections
      end

      source do
        actions do
          read {:master_read, :read}
          get {:master_get, :read}
        end

        preload do
          always [:health]
          master [:site]
        end
      end

      columns do
        default_sort inserted_at: :desc

        column :name do
          static true
          requires [:id, :name, :description, :site_id, :site]
          label fn -> dgettext("mishka_gervaz", "Name") end
          render &ConnectionCells.name/2

          ui do
            width "minmax(200px,2fr)"
          end
        end

        column :kind do
          label fn -> dgettext("mishka_gervaz", "Kind") end
          render &ConnectionCells.kind/1
        end

        column :sealed do
          static true
          requires [:id]
          label fn -> dgettext("mishka_gervaz", "Secret") end
          render &ConnectionCells.sealed/1
        end

        column :last_used_at do
          label fn -> dgettext("mishka_gervaz", "Last used") end
          render &ConnectionCells.last_used/1
        end

        column :health do
          static true
          requires [:id, :health, :ends_at]
          label fn -> dgettext("mishka_gervaz", "Health") end
          render &ConnectionCells.health/1
        end
      end

      filters do
        filter :q, :text do
          apply fn query, value, _assigns ->
            Ash.Query.filter(query, contains(name, ^value) or contains(kind, ^value))
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "Search by name or kind…") end
          end
        end

        filter :look, :tabs do
          include_all false
          counts &ConnectionCells.counts/1

          options [
            {dgettext_noop("mishka_gervaz", "All"), "all"},
            {dgettext_noop("mishka_gervaz", "Needs a look"), "look"},
            {dgettext_noop("mishka_gervaz", "Paused"), "paused"}
          ]

          ui do
            label fn -> dgettext("mishka_gervaz", "Show") end
          end

          apply fn
            query, "look", _assigns ->
              Ash.Query.filter(query, health in ^ConnectionCells.look())

            query, "paused", _assigns ->
              Ash.Query.filter(query, health == :paused)

            query, _all, _assigns ->
              query
          end
        end
      end

      row_actions do
        action :open do
          type :event
          event "open_connection"

          ui do
            label fn -> dgettext("mishka_gervaz", "Open") end
            icon "edit"
          end
        end
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:connection"

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :numbered
        page_size 20
        max_page_size 50
      end

      empty_state message:
                    dgettext_noop(
                      "mishka_gervaz",
                      "No connection yet. New connection makes one."
                    ),
                  filtered_message: dgettext_noop("mishka_gervaz", "No connection matches."),
                  icon: "key"

      error_state message: dgettext_noop("mishka_gervaz", "The connections could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    form do
      identity do
        name :connection
      end

      source do
        actions do
          create {:master_create, :create}
          update {:master_update, :update}
          read {:master_get, :read}
        end
      end

      groups do
        group :what do
          fields [
            :site_id,
            :name,
            :description,
            :kind,
            :options,
            :base_url,
            :secret,
            :ends_in,
            :paused
          ]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :site_id, :relation do
          display_field :name
          search_field :name
          mode :search
          required true
          restricted true
          show_on :create

          ui do
            label fn -> dgettext("mishka_gervaz", "Site") end
          end
        end

        field :name, :text do
          required true
          max_length 40

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Shipping API") end

            description fn ->
              dgettext("mishka_gervaz", "Steps pick the connection by this name.")
            end
          end
        end

        field :description, :text do
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "What it is for") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Reads tracking numbers for the shop")
            end
          end
        end

        field :kind, :choice_cards do
          required true
          default "api_key"
          options &ConnectionCells.kind_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How does it sign in?") end
          end
        end

        field :options, :key_map do
          options &ConnectionCells.option_keys/1
          visible fn state -> ConnectionCells.option_keys(state) != [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Beside the secret") end
          end
        end

        field :base_url, :text do
          visible &ConnectionCells.sent?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "It may be sent to") end
            placeholder "https://api.shipping.example"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The address of the service. A step cannot send this secret anywhere else, and may give only a path under it, like /orders."
              )
            end
          end
        end

        field :secret, :password do
          virtual true

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Secret") end
            placeholder fn -> dgettext("mishka_gervaz", "paste it here") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The key, token, signing secret or password. It is sealed when it is saved and is never shown again. You can replace it, not read it."
              )
            end
          end
        end

        field :ends_in, :select do
          virtual true
          default "never"
          options &ConnectionCells.ends_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "It ends") end
          end
        end

        field :paused, :toggle do
          virtual true
          show_on :update
          derive_value fn record -> not is_nil(record.paused_at) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Paused") end

            note fn ->
              dgettext("mishka_gervaz", "No step can use it until it is switched on again.")
            end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Save the connection") end
          loading_label fn -> dgettext("mishka_gervaz", "Sealing the secret…") end
        end

        update do
          label fn -> dgettext("mishka_gervaz", "Save the connection") end
          loading_label fn -> dgettext("mishka_gervaz", "Saving…") end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
