# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.HubMcpPersonAdmin do
  @moduledoc """
  One MCP's People tab (#188, design board MCP, People): the people on the list of an MCP made
  for "only the people I list" (`MishkaAutomation.HubMcpPerson`), as a live gervaz table kept to
  one MCP (`fixed_filters: %{mcp: id}`), and the Add a person form.

  `:hub_list` reads one site's rows, `:master_hub_list` every site's (a master on All sites), the
  newest first, a page at a time. Each row loads its person as the reader may see them (`person`,
  `MishkaAutomation.Resources.Calculations.PersonShown`: one read for every row) and its live keys and sign-ins on the
  MCP with when one was last used (`numbers`,
  `MishkaAutomation.Resources.Calculations.HubMcpPersonNumbers`: one read for every row).

  Add a person runs `:add`, or `:master_add` with the MCP's site for a master. Opened from an MCP
  (its People tab) the page hands the MCP (`defaults: %{mcp_id: ...}`, the MCP picker is not
  drawn) and the form offers the people of the MCP's site, found by name or address
  (`MishkaAutomationWeb.PersonSearch`). Opened from a person (their Agent access, owner item 5)
  the page hands the person (`defaults: %{user_id: ...}`, drawn read only) and the form offers
  the MCPs of listed people of their site that are on and that they are not on yet, found by name
  or key (`HubMcp`'s `:people_picker`, `MishkaAutomationWeb.Hub.McpWindow.listable_mcps/2`). A
  handed value is left out of what the form posts and filled in from the page's, so a forged one
  is never saved.

  Live: the table follows `automation:hub_mcp_people:<site_id>:created` (`…:destroyed`), and the
  clients: a key made, used or revoked for a listed person reads their row again
  (`MishkaAutomation.Hub.Lists.people_of/1`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomationWeb.Hub.McpWindow
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    read :hub_list do
      description "One site's listed people of its MCPs, the newest first, a page at a time."
      prepare build(sort: [inserted_at: :desc, id: :desc], load: [:numbers, :person])

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :master_hub_list do
      description "Every site's listed people of their MCPs: a master on All sites."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      prepare build(sort: [inserted_at: :desc, id: :desc], load: [:numbers, :person])

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :master_get do
      description "One listed person of any site, for a master."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end
  end

  calculations do
    calculate :person,
              :map,
              {MishkaAutomation.Resources.Calculations.PersonShown, by: :user_id} do
      description "The person on the list as the reader may see them: a name and an address, nil when the account is gone."
    end

    calculate :numbers,
              :map,
              MishkaAutomation.Resources.Calculations.HubMcpPersonNumbers do
      public? true
      description "Their live keys and sign-ins on the MCP, and when one was last used."
    end
  end

  mishka_gervaz do
    form do
      identity do
        name :hub_mcp_person
      end

      source do
        actions do
          create {:master_add, :add}
          read {:master_get, :read}
        end

        access :update, false
      end

      fields do
        field :site_id, :hidden do
          restricted true
          show_on :create
        end

        field :mcp_id, :relation do
          resource MishkaAutomation.HubMcp
          display_field :name
          search_field :name
          mode :search
          required true
          restricted &McpWindow.mcp_handed?/1
          load_action {:master_people_picker, :people_picker}
          load &McpWindow.listable_mcps/2

          ui do
            label fn -> dgettext("mishka_gervaz", "The MCP") end
            placeholder fn -> dgettext("mishka_gervaz", "Search MCPs by name or key") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "An MCP of the people you list, on this person's site. Their key on it acts as them."
              )
            end

            empty_text fn ->
              dgettext(
                "mishka_gervaz",
                "This site has no MCP of listed people. Make one for them."
              )
            end
          end
        end

        field :user_id, :relation do
          resource MishkaCmsCore.Accounts.User
          display_field &MishkaAutomationWeb.Pickers.person_label/2
          search_field :email
          mode :search
          required true
          readonly &McpWindow.person_handed?/1
          load_action :picker_read
          load &McpWindow.people/2

          ui do
            label fn -> dgettext("mishka_gervaz", "The person") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by name or address") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A person of this site. A person who is not staff only reads, and only while \"Site users may connect agents\" is on."
              )
            end
          end
        end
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
        name :hub_mcp_people
        route "/admin/dashboard/automation/hub"
        stream_name :hub_mcp_people
      end

      source do
        actions do
          read {:master_hub_list, :hub_list}
          get {:master_get, :read}
        end
      end

      columns do
        column :user do
          static true
          requires [:id, :site_id, :mcp_id, :user_id, :inserted_at]
          label fn -> dgettext("mishka_gervaz", "Person") end
        end
      end

      filters do
        filter :mcp, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.filter(query, mcp_id == ^value) end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:hub_mcp_people"
        events ["created", "destroyed"]

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end

        also MishkaAutomation.HubClient,
          prefix: "automation:hub_clients",
          events: ["created", "updated"],
          rows: &MishkaAutomation.Hub.Lists.people_of/1
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50

        ui do
          show_total false
        end
      end

      empty_state message: dgettext_noop("mishka_gervaz", "Nobody is on its list yet"),
                  icon: "user"

      error_state message: dgettext_noop("mishka_gervaz", "The people could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.HubMcpPeopleRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
