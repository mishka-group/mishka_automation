# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.HubCallAdmin do
  @moduledoc """
  The MCP hub pages' (#181, #67) half of `MishkaAutomation.HubCall`: "Every call, as it happens",
  the call log of the hub page and of One client's Calls tab.

  `:hub_log` reads one site's calls, `:master_hub_log` every site's (a master on All sites), the
  newest first, a page at a time. The hidden filters `client` (`client_id`), `tool` and `outcome`
  keep one client's, one tool's or one outcome's calls, and `since` those from a time on; One client
  fixes `client` (`fixed_filters`), a tool's page `tool`, a machine's page `client` and `since`, and
  a server's page `tools` (an inside server's, by name) or `tool` with `of_site` (an outside
  server's, whose prefix another site's server may have too). Each row loads its client's name and whom it acted as:
  in one site as the reader may see them (`user_text`), on All sites the account itself.

  The policies are the resource's: a person reads the calls of their own keys, the hub's manage
  area every call of its site, a master every site's.

  ## Live

  A call written or settled publishes `automation:hub_call:created` and
  `automation:hub_call:<site_id>:created` (`…:updated`), its clear arguments taken out
  (`MishkaAutomation.HubCall.message/1`), which the table follows: a new call slides in at the top.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource],
    notifiers: [Ash.Notifier.PubSub]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Resources.Calculations.PersonText
  alias MishkaAutomation.Resources.Preparations.HubCallRows
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    read :hub_log do
      description "One site's hub calls, the newest first, a page at a time; `client_id`, `tool` and `outcome` keep some."
      argument :client_id, :uuid
      argument :tool, :string
      argument :outcome, :string

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false

      prepare HubCallRows
    end

    read :master_hub_log do
      description "Every site's hub calls, the newest first, a page at a time: a master on All sites."
      multitenancy :bypass
      argument :client_id, :uuid
      argument :tool, :string
      argument :outcome, :string
      validate {TenantContext, require_master: true}

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false

      prepare HubCallRows
    end

    read :master_numbers do
      description "Every site's calls at once, for the hub's numbers of a master on All sites (`MishkaAutomation.Hub.Numbers`), and a tool's calls."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
    end

    read :master_get do
      description "One call of any site: a master's drawer of a call on All sites."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end
  end

  pub_sub do
    publish :log, ["hub_call", [nil, :site_id], "created"]
    publish :settle, ["hub_call", [nil, :site_id], "updated"]
  end

  calculations do
    calculate :user_text, :string, {PersonText, relationship: :user} do
      public? true
      description "Whom the call acted as, as the reader may see them."
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :hub_calls
        route "/admin/dashboard/automation/hub"
        stream_name :hub_calls
      end

      source do
        actions do
          read {:master_hub_log, :hub_log}
          get {:master_get, :read}
        end

        preload do
          master [:site]
        end
      end

      columns do
        column :tool do
          static true

          requires [
            :id,
            :site_id,
            :client_id,
            :tool,
            :group,
            :outcome,
            :reason,
            :answer,
            :ms,
            :card_id,
            :inserted_at
          ]

          label fn -> dgettext("mishka_gervaz", "Call") end
          render &MishkaAutomationWeb.Hub.Cells.call_cell/1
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
        filter :group, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.filter(query, group == ^value) end
        end

        filter :client, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :client_id, value)
          end
        end

        filter :since, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.filter(query, inserted_at >= ^value)
          end
        end

        filter :tool, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :tool, value)
          end
        end

        filter :outcome, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :outcome, value)
          end
        end

        filter :tools, :text do
          visible false
          apply fn query, value, _assigns -> HubCallRows.on_tools(query, value) end
        end

        filter :of_site, :text do
          visible false
          apply fn query, value, _assigns -> HubCallRows.of_site(query, value) end
        end
      end

      row do
        event "hub_call_open"
        payload fn record -> %{id: record.id} end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:hub_call"
        events ["created", "updated"]

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50
      end

      url_sync do
        enabled false
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No call yet"),
                  icon: "terminal"

      error_state message: dgettext_noop("mishka_gervaz", "The calls could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.HubCallRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
