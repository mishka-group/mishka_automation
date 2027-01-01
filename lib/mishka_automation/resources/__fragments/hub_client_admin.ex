# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.HubClientAdmin do
  @moduledoc """
  The MCP hub page's (#181) half of `MishkaAutomation.HubClient`: the Clients table (the hub's
  card of four, its own page of every client and One person's Agent access tab), the "New access
  key" form, and the reads One client (#67) opens a client with.

  ## The reads

  `:hub_list` reads one site's clients, `:master_hub_list` every site's (a master on All sites),
  the newest first, a page at a time. `connected: true` keeps those connected now: not revoked,
  and used in the last 5 minutes (`connected_minutes/0`; the sign-in notes a client's use at
  most once a minute). `first: 8` reads only eight: the ones that still work (`works_now`: not
  revoked, not ended) first, then the rest, each the most recently used first (the card). `q`
  keeps the clients whose name or person every word of it finds. The table's hidden `kind` filter
  keeps the keys (`key`) or the agents' sign-ins (`agent`), the hub's OAuth clients drawer; the
  hidden `group` filter the clients of one tool group, the hub's group drawer.
  `:master_get` reads one client of any site, for a master.

  Each row loads whom it acts as as the reader may see them (`user_text`,
  `MishkaAutomation.Resources.Calculations.PersonText`; on All sites the account itself) and
  whether it is connected now (`connected_now`), in the read's own queries.

  ## The form

  "New access key" runs `:master_issue` for a master on All sites (who picks the site) and `:issue`
  for everyone else (`MishkaAutomation.HubClient`). Read only starts on; a master or staff of the
  site turns it off to let the key change what its person may change, unless the key acts as a
  site user: then it is locked on (`MishkaAutomationWeb.Hub.KeyWindow.person_picked/2`). Its name
  is small letters, digits and `-`, starting with a letter. "How tools are sent" starts as its MCP
  says (empty `list_mode`); Always search or Always the full list is the key's own choice
  (`MishkaAutomationWeb.Hub.KeyWindow.list_mode_options/0`). The clear key comes back once, in the
  saved record's `token` metadata, and the page shows it in a drawer.

  "It acts as" offers the site's people who may use the MCP picked
  (`MishkaAutomationWeb.Pickers.key_people/2`), each as `Name - email - site`, found by name or
  address (`MishkaAutomationWeb.PersonSearch`). A person who may not use it reads why under the
  field as soon as they are picked (`live_errors`). Opened from one MCP's page, the MCP is that
  one, on its site, and neither can be changed (`MishkaAutomationWeb.Hub.KeyWindow.for_mcp/3`): a refused save
  never moves the key to another MCP.

  ## Live

  A client made or changed publishes `automation:hub_clients:created` and
  `automation:hub_clients:<site_id>:created` (`…:updated`), which the table follows: a new key
  slides in, a revoked one turns rose, a used one turns green. It follows the lists of the MCPs too:
  a person put on one or taken off reads their clients there again
  (`MishkaAutomation.Hub.Lists.clients_of/1`), as `off_list` says which the hub refuses.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource],
    notifiers: [Ash.Notifier.PubSub]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.HubMcpPerson
  alias MishkaAutomation.Resources.Calculations.PersonText
  alias MishkaAutomation.Resources.Preparations.HubClientRows
  alias MishkaAutomationWeb.Hub.KeyWindow
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @connected 5
  @name ~r/^[a-z][a-z0-9-]*$/

  actions do
    read :hub_list do
      description "One site's clients of the MCP hub, the newest first, a page at a time; `connected` keeps those connected now."
      argument :connected, :boolean
      argument :person, :uuid
      argument :q, :string
      argument :first, :integer

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false

      prepare HubClientRows
    end

    read :master_hub_list do
      description "Every site's clients of the MCP hub, the newest first, a page at a time: a master on All sites."
      multitenancy :bypass
      argument :connected, :boolean
      argument :person, :uuid
      argument :q, :string
      argument :first, :integer
      validate {TenantContext, require_master: true}

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false

      prepare HubClientRows
    end

    read :master_numbers do
      description "Every site's clients at once, for the hub's numbers of a master on All sites (`MishkaAutomation.Hub.Numbers`)."
      multitenancy :allow_global
      validate {TenantContext, require_master: true}
    end

    read :master_get do
      description "One client of any site: a master's One client page on All sites."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      prepare HubClientRows
    end

    read :master_of_calls do
      description "The clients of calls on any site, by the calls' rows: a master's call log on All sites, and the agents that called a tool."
      multitenancy :bypass_all
      pagination offset?: true, countable: true, required?: false
      validate {TenantContext, require_master: true}
    end
  end

  validations do
    validate match(:name, @name),
      on: [:create],
      where: [action_is([:issue, :master_issue])],
      message: "Small letters, digits and \"-\" only, starting with a letter."
  end

  pub_sub do
    publish_all :create, [[nil, :site_id], "created"]
    publish_all :update, [[nil, :site_id], "updated"]
  end

  relationships do
    has_many :calls, MishkaAutomation.HubCall do
      destination_attribute :client_id
      description "The calls it made through the hub."
    end
  end

  calculations do
    calculate :calls_today,
              :integer,
              {MishkaAutomation.Resources.Calculations.Today, of: :calls} do
      public? true
      description "How many calls it made through the hub today."
    end

    calculate :user_text, :string, {PersonText, relationship: :user} do
      public? true
      description "Whom it acts as, as the reader may see them."
    end

    calculate :made_by_text, :string, {PersonText, relationship: :made_by} do
      public? true
      description "Who made it, as the reader may see them."
    end

    calculate :connected_now,
              :boolean,
              expr(is_nil(revoked_at) and last_used_at >= ago(^@connected, :minute)) do
      public? true

      description "Whether it called the hub in the last #{@connected} minutes and is not revoked."
    end

    calculate :only_reads, :boolean, MishkaAutomation.Resources.Calculations.HubOnlyReads do
      public? true
      description "Whether it only reads: its own Read only, or its MCP's."
    end

    calculate :works_now, :boolean, expr(is_nil(revoked_at) and ends_at > now()) do
      public? true
      description "Whether its key or sign-in still works: not revoked and not ended."
    end

    calculate :off_list, :boolean, MishkaAutomation.Resources.Calculations.HubOffList do
      public? true

      description "Whether its MCP is only for the people listed and its person is not on the list (a master needs no place there), so the hub refuses its calls until they are."
    end
  end

  mishka_gervaz do
    form do
      identity do
        name :hub_key
      end

      source do
        actions do
          create {:master_issue, :issue}
          read {:master_get, :read}
        end

        access :update, false
      end

      groups do
        group :key do
          fields [
            :site_id,
            :name,
            :user_id,
            :group,
            :read_only,
            :ends_in_days,
            :calls_a_minute,
            :list_mode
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
          restricted true
          readonly &KeyWindow.site_fixed?/1
          required true
          show_on :create

          ui do
            span 2
            label &SiteField.label/0
          end
        end

        field :name, :text do
          required true
          max_length 30

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "nightly-report") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Small letters, digits and \"-\", starting with a letter. Shown in the call log."
              )
            end
          end
        end

        field :user_id, :relation do
          virtual true
          resource MishkaCmsCore.Accounts.User
          display_field &MishkaAutomationWeb.Pickers.person_label/2
          search_field :email
          mode :search
          load_action :picker_read
          load &MishkaAutomationWeb.Pickers.key_people/2
          readonly &KeyWindow.person_fixed?/1
          depends_on :site_id
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "It acts as") end
            placeholder fn -> dgettext("mishka_gervaz", "You") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A key cannot do more than this person. Only a holder of the hub's manage area names another person of the site."
              )
            end
          end
        end

        field :group, :select do
          mode :search
          page_size 20
          required true
          default "read"
          options &MishkaAutomationWeb.Hub.KeyWindow.group_options/1
          readonly &KeyWindow.group_fixed?/1
          visible &KeyWindow.group_free?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "MCP") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the MCPs by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No MCP matches") end
            description &KeyWindow.group_text/1
          end
        end

        field :fixed_group, :hidden do
          virtual true
          show_on :create
        end

        field :fixed_tools, :hidden do
          virtual true
          show_on :create
        end

        field :again, :hidden do
          virtual true
          show_on :create
        end

        field :fixed_person, :hidden do
          virtual true
          show_on :create
        end

        field :read_only, :toggle do
          readonly &KeyWindow.writes_locked?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Read only") end
            description &KeyWindow.read_only_text/1
          end
        end

        field :site_user, :hidden do
          virtual true
          show_on :create
        end

        field :ends_in_days, :select do
          virtual true
          default "90"
          options &KeyWindow.end_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "It ends after") end
          end
        end

        field :calls_a_minute, :number do
          required true
          default 60

          ui do
            label fn -> dgettext("mishka_gervaz", "Calls a minute, at most") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "1 to 600. Over it a call is refused and told when to try again."
              )
            end
          end
        end

        field :list_mode, :choice_cards do
          default ""
          options &KeyWindow.list_mode_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How tools are sent") end
          end
        end
      end

      layout do
        notice :fixed_mcp do
          position {:before_group, :key}
          type :neutral
          render &KeyWindow.fixed_mcp/2
          show_when &KeyWindow.group_fixed?/1
        end
      end

      hooks do
        on_validate &KeyWindow.person_picked/2
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    table do
      identity do
        name :hub_clients
        route "/admin/dashboard/automation/hub"
        stream_name :hub_clients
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
            :kind,
            :group,
            :read_only,
            :live_alone,
            :only_reads,
            :revoked_at,
            :revoked_why,
            :last_used_at,
            :connected_now,
            :off_list,
            :calls_today,
            :prefix,
            :ends_at,
            :inserted_at
          ]

          label fn -> dgettext("mishka_gervaz", "Client") end
          render &MishkaAutomationWeb.Hub.Cells.client_cell/1
        end

        column :site do
          source {:site, :name}
          label fn -> dgettext("mishka_gervaz", "Site") end

          ui do
            type :site
          end
        end
      end

      filters do
        filter :person, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :person, value)
          end
        end

        filter :kind, :text do
          visible false

          apply fn query, value, _assigns -> HubClientRows.of_kind(query, value) end
        end

        filter :group, :text do
          visible false
          apply fn query, value, _assigns -> HubClientRows.of_group(query, value) end
        end

        filter :first, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :first, value)
          end
        end

        filter :q, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :q, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "A name or a person…") end
          end
        end

        filter :state, :select do
          options &MishkaAutomationWeb.Hub.Cells.state_options/0
          apply fn query, value, _assigns -> HubClientRows.in_state(query, value) end
          counts &HubClientRows.state_counts/2

          ui do
            label fn -> dgettext("mishka_gervaz", "State") end
            prompt dgettext_noop("mishka_gervaz", "Every client")
          end
        end
      end

      events do
        relation_filter MishkaAutomationWeb.PageFilters
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:hub_clients"
        events ["created", "updated"]

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end

        also HubMcpPerson,
          prefix: "automation:hub_mcp_people",
          events: ["created", "destroyed"],
          rows: &MishkaAutomation.Hub.Lists.clients_of/1
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50

        ui do
          show_total false
        end
      end

      url_sync do
        mode :read_only
        params [:filters]
        prefix "hc"
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No client yet"),
                  filtered_message: dgettext_noop("mishka_gervaz", "No client matches"),
                  icon: "key"

      error_state message: dgettext_noop("mishka_gervaz", "The clients could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.HubClientRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc "How many minutes after its last call a client counts as connected now."
  @spec connected_minutes() :: pos_integer()
  def connected_minutes, do: @connected
end
