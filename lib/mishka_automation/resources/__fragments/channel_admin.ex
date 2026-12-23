# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.ChannelAdmin do
  @moduledoc """
  The gervaz table and form of `MishkaAutomation.Channel`, drawn by the Chat channels part of the
  Settings page (`MishkaAutomationWeb.Settings.Channels`).

  ## The table

  One row per channel of the site, or of every site for a master on All sites (`:master_read`,
  each row with its site's name), newest first, drawn by `MishkaAutomationWeb.Templates.ChannelRows`:
  its name with the Custom chip, how it is sent (`POST /v2/messages`) and its connection. A
  search on the name or the connection. Pressing a row opens its edit window. Rows follow
  `automation:channel[:<site_id>]:created|updated|destroyed`.

  ## The form

  "Add a channel" and its edit, through the site's actions or, for a master on All sites, the
  master's (`:master_create`, `:master_update`, `:master_get`): a master's Site field (on create
  only), Name, Connection (a search of the form's site's connections that are sent), Method, Path,
  Body, Header of its key and What it is for.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomationWeb.Settings.ChannelCells

  mishka_gervaz do
    table do
      identity do
        name :channels
        route "/admin/dashboard/automation/settings"
        stream_name :channels
      end

      source do
        actions do
          read {:master_read, :read}
          get {:master_get, :read}
        end

        preload do
          master [:site]
        end
      end

      columns do
        default_sort inserted_at: :desc

        column :name do
          static true
          requires [:id, :name, :slug, :connection, :method, :path, :site_id, :inserted_at]
          label fn -> dgettext("mishka_gervaz", "Name") end
        end
      end

      filters do
        filter :q, :text do
          apply fn query, value, _assigns ->
            Ash.Query.filter(query, contains(name, ^value) or contains(connection, ^value))
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "Search by name or connection…") end
          end
        end
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:channel"

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50
      end

      empty_state message:
                    dgettext_noop(
                      "mishka_gervaz",
                      "No channel of your own yet. Add a channel makes one."
                    ),
                  filtered_message: dgettext_noop("mishka_gervaz", "No channel matches."),
                  icon: "chat"

      error_state message: dgettext_noop("mishka_gervaz", "The channels could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.ChannelRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    form do
      identity do
        name :channel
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
          fields [:site_id, :name, :connection, :method, :path, :body, :key_header, :note]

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
            label &SiteField.label/0
          end
        end

        field :name, :text do
          required true
          max_length 40

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Team pager") end

            description fn ->
              dgettext("mishka_gervaz", "A Send a message step picks the channel by this name.")
            end
          end
        end

        field :connection, :select do
          required true
          mode :search
          page_size 15
          options &ChannelCells.connection_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Connection") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the connections by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No connection of this site is sent") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It signs each message and says where it goes. Its secret stays in the connection."
              )
            end
          end
        end

        field :method, :segmented do
          default "post"
          options &ChannelCells.method_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Method") end
          end
        end

        field :path, :text do
          required true
          max_length 512

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Path") end
            placeholder "/v2/messages"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A path under the connection's address. A full address, // or .. is refused."
              )
            end
          end
        end

        field :body, :textarea do
          required true
          max_length 20_000

          ui do
            span 2
            rows 4
            label fn -> dgettext("mishka_gervaz", "Body") end
            placeholder fn -> ~s({"to": "{{to}}", "text": "{{text}}"}) end
            description &ChannelCells.body_text/0
          end
        end

        field :key_header, :text do
          max_length 64

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Header of its key") end
            placeholder "Idempotency-Key"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only when the service does a repeated send with one key once. A step then sends its key in this header and is tried again after a failure. Empty: it is tried once."
              )
            end
          end
        end

        field :note, :text do
          max_length 200

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What it is for") end
            placeholder fn -> dgettext("mishka_gervaz", "Pages the on-call person") end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Save the channel") end
          loading_label fn -> dgettext("mishka_gervaz", "Saving…") end
        end

        update do
          label fn -> dgettext("mishka_gervaz", "Save the channel") end
          loading_label fn -> dgettext("mishka_gervaz", "Saving…") end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
