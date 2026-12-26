# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.HubServerAdmin do
  @moduledoc """
  The MCP hub pages' half of `MishkaAutomation.HubServer` (#36, #66): the "Add a server" form
  (also "Edit" on One server), the "Limits" form, the Outside servers table of the hub page, and
  the reads One server opens a server with.

  ## The reads

  `:hub_list` reads one site's servers that are not removed, `:master_hub_list` every site's (a
  master on All sites), the newest first, a page at a time; `:master_get` one server of any site.

  ## The forms

  "Add a server" runs `:master_add` for a master on All sites (who picks the site) and `:add` for
  everyone else; "Edit" runs `:edit`. Four tabs: Address (name, kind, address, and an API's
  description), Sign-in (how
  callers sign in, the shared key and its header), Tools (the names' prefix, the group, what its
  tools may do at first, when an answer is shortened) and Limits. The key is sealed when it is
  saved and never shown again: an empty key on Edit keeps it. "Limits" runs `:limits`.

  ## Live

  A server made or changed publishes `automation:hub_servers:created` and
  `automation:hub_servers:<site_id>:created` (`…:updated`), which the table follows.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource],
    notifiers: [Ash.Notifier.PubSub]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Resources.Calculations.PersonText
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    read :hub_list do
      description "One site's outside servers that are not removed, the newest first, a page at a time."
      filter expr(is_nil(removed_at))
      prepare build(sort: [inserted_at: :desc], load: [:calls_numbers])

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :master_hub_list do
      description "Every site's outside servers that are not removed: a master on All sites."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      filter expr(is_nil(removed_at))
      prepare build(sort: [inserted_at: :desc], load: [:calls_numbers])

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :master_get do
      description "One server of any site: a master's One server page on All sites."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end
  end

  calculations do
    calculate :calls_numbers, :map, MishkaAutomation.Resources.Calculations.HubServerNumbers do
      public? true
      description "Its calls of each of the last 24 hours and its usual wait."
    end

    calculate :added_by_text, :string, {PersonText, relationship: :added_by} do
      description "Who added it, as the reader may see them."
    end

    calculate :key_changed_by_text, :string, {PersonText, relationship: :key_changed_by} do
      description "Who changed its shared key last, as the reader may see them."
    end
  end

  pub_sub do
    publish_all :create, [[nil, :site_id], "created"]
    publish_all :update, [[nil, :site_id], "updated"]
  end

  mishka_gervaz do
    form do
      identity do
        name :hub_server
      end

      source do
        actions do
          create {:master_add, :add}
          update {:master_edit, :edit}
          read {:master_get, :read}
        end
      end

      groups do
        group :address do
          fields [:site_id, :name, :kind, :url, :spec]

          ui do
            columns 2
          end
        end

        group :sign_in do
          fields [:auth, :key, :key_header]

          ui do
            columns 2
          end
        end

        group :tools do
          fields [:prefix, :group, :first_rule, :shorten_after]

          ui do
            columns 2
          end
        end

        group :limits do
          fields [:calls_a_minute, :give_up_after, :stop_after, :try_again_after]

          ui do
            columns 2
          end
        end
      end

      layout do
        mode :tabs
        navigation :free

        step :address do
          groups [:address]

          ui do
            label fn -> dgettext("mishka_gervaz", "Address") end
          end
        end

        step :sign_in do
          groups [:sign_in]

          ui do
            label fn -> dgettext("mishka_gervaz", "Sign-in") end
          end
        end

        step :tools do
          groups [:tools]

          ui do
            label fn -> dgettext("mishka_gervaz", "Tools") end
          end
        end

        step :limits do
          groups [:limits]

          ui do
            label fn -> dgettext("mishka_gervaz", "Limits") end
          end
        end
      end

      fields do
        field :site_id, :relation do
          display_field :name
          search_field :name
          mode :search
          restricted true
          required true
          show_on :create

          ui do
            label &SiteField.label/0
          end
        end

        field :name, :text do
          required true
          max_length 40

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "GitHub") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "At most 40 characters. Shown on the hub and in the call log."
              )
            end
          end
        end

        field :kind, :choice_cards do
          default "mcp"
          options &Facts.kind_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What is it?") end
          end
        end

        field :url, :text do
          required true
          max_length 2000

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Address") end
            placeholder "https://mcp.example.com/mcp"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only https. The hub never calls an address inside your own network."
              )
            end
          end
        end

        field :spec, :text do
          required true
          max_length 2000
          visible &Facts.api_kind?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Address of the OpenAPI file") end
            placeholder "https://api.example.com/openapi.json"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "OpenAPI 3, as JSON or YAML. The hub reads its tools from this file. Calls go only to the address above, whatever the file says."
              )
            end
          end
        end

        field :auth, :choice_cards do
          default "oauth"
          options &Facts.auth_options/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How callers sign in") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A person signs in the first time they use a tool of this server. Until then they do not see its tools."
              )
            end
          end
        end

        field :key, :password do
          virtual true
          visible &Facts.key_sign_in?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "The key") end
            placeholder fn -> dgettext("mishka_gervaz", "paste it here") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Sealed when saved. Nobody can read it again, not even a master. When editing, empty keeps the old key."
              )
            end
          end
        end

        field :key_header, :text do
          default "Authorization"
          max_length 80
          visible &Facts.key_sign_in?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Sent in the header") end
          end
        end

        field :prefix, :text do
          required true
          max_length 30

          ui do
            label fn -> dgettext("mishka_gervaz", "Start of its tool names") end
            placeholder "github"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Small letters, digits and _, starting with a letter. Its tools are named outside:<this>:<tool>, so two servers never share a tool name."
              )
            end
          end
        end

        field :group, :select do
          default "dev"
          options &Facts.server_group_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Tool group") end
          end
        end

        field :first_rule, :choice_cards do
          default "by_risk"
          options &Facts.first_rule_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What its tools may do at first") end
          end
        end

        field :shorten_after, :number do
          default 8000

          ui do
            label fn -> dgettext("mishka_gervaz", "Shorten an answer longer than (tokens)") end

            description fn ->
              dgettext("mishka_gervaz", "500 to 50,000. The model gets the start and the end.")
            end
          end
        end

        field :calls_a_minute, :number do
          required true
          default 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Calls a minute, for one caller") end
            description fn -> dgettext("mishka_gervaz", "1 to 6,000.") end
          end
        end

        field :give_up_after, :number do
          required true
          default 20

          ui do
            label fn -> dgettext("mishka_gervaz", "Give up after (seconds)") end
            description fn -> dgettext("mishka_gervaz", "1 to 300.") end
          end
        end

        field :stop_after, :number do
          required true
          default 5

          ui do
            label fn -> dgettext("mishka_gervaz", "Stop calling it after (failures in a row)") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "1 to 50. The circuit breaker: the server then shows as unreachable."
              )
            end
          end
        end

        field :try_again_after, :number do
          required true
          default 60

          ui do
            label fn -> dgettext("mishka_gervaz", "Try again after (seconds)") end
            description fn -> dgettext("mishka_gervaz", "5 to 3,600.") end
          end
        end
      end

      hooks do
        on_validate &Facts.fitting_auth/2
      end

      presentation do
        debounce 300
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    table do
      identity do
        name :hub_servers
        route "/admin/dashboard/automation/hub"
        stream_name :hub_servers
      end

      source do
        actions do
          read {:master_hub_list, :hub_list}
          get {:master_get, :read}
        end

        preload do
          master [:site]
        end
      end

      columns do
        column :name do
          static true

          requires [
            :id,
            :site_id,
            :name,
            :url,
            :auth,
            :group,
            :health,
            :tools,
            :last_ms,
            :calls_numbers,
            :inserted_at
          ]

          label fn -> dgettext("mishka_gervaz", "Server") end
        end

        column :site do
          source {:site, :name}
          label fn -> dgettext("mishka_gervaz", "Site") end

          ui do
            type :site
          end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:hub_servers"
        events ["created", "updated"]

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No outside server yet"),
                  icon: "server"

      error_state message: dgettext_noop("mishka_gervaz", "The servers could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.HubServerRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
