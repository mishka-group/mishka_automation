# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.HubMcpAdmin do
  @moduledoc """
  The MCP hub pages' half of `MishkaAutomation.HubMcp` (#188): the "Made here" table of the hub
  page, the New MCP and Edit form, and the reads One MCP opens an MCP with.

  ## The reads

  `:hub_list` reads one site's MCPs, paused ones too, by name, a page at a time; `:master_hub_list`
  every site's, for a master on All sites; `:master_get` one MCP of any site. The table's `state`
  filter keeps the ones on (`"on"`) or paused (`"paused"`), each counted in one read
  (`MishkaAutomation.Resources.Preparations.HubMcpRows.counts/1`). Each row loads its numbers (`numbers`: live keys and sign-ins, the people
  on them, its calls today; two reads for every row of a site,
  `MishkaAutomation.Resources.Calculations.HubMcpNumbers`) and how many people its list holds
  (`listed`, an aggregate in the read's own query).

  Given `person` (the table's hidden `person` filter), each reads the MCPs that person may use
  and those whose list waits for them instead, for the person page's Agent access (owner item 5,
  `MishkaAutomation.Resources.Preparations.HubMcpForPerson`, the view `:person`), and each row
  loads `person_on` (`MishkaAutomation.Resources.Calculations.HubMcpPersonOn`) in place of
  `numbers` and `listed`: how they may use it, their list row, why they wait, their keys, agents
  and calls today. A page of 20 costs the same queries as a page of one.

  ## The form

  New MCP runs `:master_add` for a master on All sites (who picks the site) and `:add` for everyone
  else; Edit runs `:master_edit` or `:edit`. Its fields: the site, a name, the address (only when
  it is made: it never changes), what it is for, the tools (searched and ticked,
  `MishkaAutomationWeb.Templates.ToolsPick`), Read only, how tools are sent (Auto, Always search,
  Always the full list), who may use it (four cards: the fourth,
  Anyone, off on a site a master did not open, #188 stage 7; with it, a why and the two limits a
  minute, and the picker lists only tools open to anyone) and, for "Only the people I list", the
  people (the site's own, found by name or address,
  `MishkaAutomationWeb.PersonSearch`).

  ## Live

  The table follows `automation:hub_mcps:<site_id>:created` (`…:updated`, `…:destroyed`), which the
  resource publishes: a new MCP slides in, a paused one turns grey, a removed one leaves, on every
  admin page of the site. It also follows the lists (`MishkaAutomation.HubMcpPerson`) and the keys
  (`MishkaAutomation.HubClient`, `HubMcpRows.of_client/1`): the MCP a change names is read again,
  so its counts move at once, and on a person's page an MCP they are put on slides in and one
  they are taken off leaves. The person's view keeps its total (`show_total true`, one count a
  load and a change), so their last MCP leaving draws the empty state: a `:load_more` table with
  no count keeps the total of the rows it loaded.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Resources.Preparations.HubMcpRows
  alias MishkaAutomationWeb.Hub.McpWindow
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    read :hub_list do
      description "One site's MCPs, paused ones too, by name, a page at a time; with `person`, the MCPs that person may use and those whose list waits for them."

      argument :person, :uuid do
        description "The person whose MCPs are read: the person page's Agent access."
      end

      prepare build(sort: [name: :asc, id: :asc])
      prepare {MishkaAutomation.Resources.Preparations.HubMcpForPerson, load: [:numbers, :listed]}

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :master_hub_list do
      description "Every site's MCPs: a master on All sites."
      multitenancy :bypass

      argument :person, :uuid do
        description "The person whose MCPs are read, on their own site or, for a master, every site."
      end

      validate {TenantContext, require_master: true}
      prepare build(sort: [name: :asc, id: :asc])
      prepare {MishkaAutomation.Resources.Preparations.HubMcpForPerson, load: [:numbers]}

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :people_picker do
      description "The MCPs of listed people of one site that are on, by name: Add to an MCP's picker."
      filter expr(access == :people and is_nil(paused_at))
      prepare build(sort: [name: :asc, id: :asc], select: [:id, :site_id, :key, :name])

      pagination offset?: true, countable: true, default_limit: 20, required?: false
    end

    read :master_people_picker do
      description "The MCPs of listed people of every site that are on: a master's Add to an MCP."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      filter expr(access == :people and is_nil(paused_at))
      prepare build(sort: [name: :asc, id: :asc], select: [:id, :site_id, :key, :name])

      pagination offset?: true, countable: true, default_limit: 20, required?: false
    end

    read :master_get do
      description "One MCP of any site: a master's One MCP page and Edit on All sites."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end
  end

  aggregates do
    count :listed, :people do
      public? true
      authorize? false
      description "How many people its list holds."
    end
  end

  calculations do
    calculate :numbers, :map, MishkaAutomation.Resources.Calculations.HubMcpNumbers do
      public? true
      description "Its live keys and sign-ins, the people on them and its calls today."
    end

    calculate :person_on, :map, MishkaAutomation.Resources.Calculations.HubMcpPersonOn do
      public? true

      description "What one person has on it: how they may use it, their list row, why they wait, their keys, agents and calls today."

      argument :person, :struct do
        allow_nil? false
        constraints instance_of: MishkaCmsCore.Accounts.User
      end
    end
  end

  mishka_gervaz do
    form do
      identity do
        name :hub_mcp
      end

      source do
        actions do
          create {:master_add, :add}
          update {:master_edit, :edit}
          read {:master_get, :read}
        end
      end

      groups do
        group :mcp do
          fields [
            :site_id,
            :name,
            :key,
            :summary,
            :access,
            :why,
            :calls_a_minute_each,
            :calls_a_minute,
            :apps,
            :tool_groups,
            :servers,
            :tools,
            :excludes,
            :master_tools,
            :reads_only,
            :list_mode,
            :people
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
          readonly &McpWindow.person_fixed?/1
          required true
          show_on :create

          ui do
            span 2
            label &SiteField.label/0
          end
        end

        field :name, :text do
          required true
          max_length 80

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Shop desk") end

            description fn ->
              dgettext("mishka_gervaz", "What people and agents read. It can be changed later.")
            end
          end
        end

        field :key, :text do
          required true
          max_length 40
          show_on :create

          ui do
            label fn -> dgettext("mishka_gervaz", "Address") end
            placeholder "shop"
            description &McpWindow.address_text/1
          end
        end

        field :summary, :textarea do
          max_length 300

          ui do
            span 2
            rows 2
            label fn -> dgettext("mishka_gervaz", "What it is for") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Orders and tickets, for the support people")
            end

            description fn ->
              dgettext("mishka_gervaz", "One sentence. It is shown on the list and on its page.")
            end
          end
        end

        field :apps, MishkaAutomationWeb.Templates.SectionsPick do
          visible &McpWindow.sections?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Whole extensions") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Every tool of the extension, and a tool it adds later too."
              )
            end
          end
        end

        field :tool_groups, MishkaAutomationWeb.Templates.SectionsPick do
          visible &McpWindow.sections?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Whole groups") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Every tool of the group, whichever extension adds it."
              )
            end
          end
        end

        field :servers, MishkaAutomationWeb.Templates.SectionsPick do
          visible &McpWindow.sections?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Whole outside servers") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Every tool the server lists, and a tool it lists later too."
              )
            end
          end
        end

        field :tools, MishkaAutomationWeb.Templates.ToolsPick do
          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Tools") end
            description &McpWindow.tools_text/1
          end
        end

        field :excludes, MishkaAutomationWeb.Templates.ToolsPick do
          visible &McpWindow.leaves_out?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Leave out") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A tool or a pattern such as runtime:* that the MCP never holds, even from a whole extension."
              )
            end
          end
        end

        field :master_tools, :toggle do
          default false
          visible &McpWindow.master_tools?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Include master-only tools") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Off, a whole extension or group never brings in a tool only a master may call."
              )
            end
          end
        end

        field :reads_only, :toggle do
          default true

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Read only") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Tools that change something are left out for every key, even a key that may change things."
              )
            end
          end
        end

        field :list_mode, :choice_cards do
          required true
          default "auto"
          options &McpWindow.list_mode_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How tools are sent") end

            description &McpWindow.list_mode_text/1
          end
        end

        field :access, :choice_cards do
          required true
          default "staff"
          options &McpWindow.access_options/1
          readonly &McpWindow.person_fixed?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Who may use it") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Every call still runs as one person, with that person's own permissions, read again on every call."
              )
            end
          end
        end

        field :why, :textarea do
          virtual true
          max_length 200
          visible &McpWindow.open?/1

          ui do
            span 2
            rows 2
            label fn -> dgettext("mishka_gervaz", "Why anyone may call it") end

            placeholder fn ->
              dgettext("mishka_gervaz", "The docs and the blog are public pages")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Needed to open it. Kept on the activity log, and its keys are revoked: an open MCP takes none."
              )
            end
          end
        end

        field :calls_a_minute_each, :number do
          visible &McpWindow.open?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Calls a minute of one address") end
            placeholder "20"
            description &McpWindow.limits_text/1
          end
        end

        field :calls_a_minute, :number do
          visible &McpWindow.open?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Calls a minute of every address") end
            placeholder "120"
          end
        end

        field :fixed_person, :hidden do
          virtual true
          show_on :create
        end

        field :people, :relation do
          virtual true
          resource MishkaCmsCore.Accounts.User
          display_field &MishkaAutomationWeb.Pickers.person_label/2
          search_field :email
          mode :search_multi
          load_action :picker_read
          load &McpWindow.people/2
          depends_on :site_id
          visible &McpWindow.people_listed?/1
          show_on :create

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "The people") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only they, and a master, get a key or may approve an agent on this MCP. Taken off the list, a key stops on its next call."
              )
            end
          end
        end
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      events MishkaAutomationWeb.Templates.ToolsPick

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    table do
      identity do
        name :hub_mcps
        route "/admin/dashboard/automation/hub"
        stream_name :hub_mcps
      end

      source do
        actions do
          read {:master_hub_list, :hub_list}
          get {:master_get, :read}
        end

        preload do
          master [:site]
        end

        archive do
          read_action {:master_archived, :archived}
          get_action {:master_get_archived, :archived}
          restore_action :restore
          destroy_action {:master_permanent_destroy, :permanent_destroy}
        end
      end

      columns do
        column :name do
          static true

          requires [
            :id,
            :site_id,
            :key,
            :name,
            :summary,
            :tools,
            :apps,
            :tool_groups,
            :servers,
            :excludes,
            :master_tools,
            :list_mode,
            :reads_only,
            :access,
            :calls_a_minute,
            :calls_a_minute_each,
            :paused_at,
            :archived_at,
            :inserted_at
          ]

          label fn -> dgettext("mishka_gervaz", "MCP") end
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
        filter :state, :tabs do
          include_all false
          counts &HubMcpRows.counts/1

          options [
            {dgettext_noop("mishka_gervaz", "All"), "all"},
            {dgettext_noop("mishka_gervaz", "On"), "on"},
            {dgettext_noop("mishka_gervaz", "Paused"), "paused"}
          ]

          apply fn query, value, _assigns -> HubMcpRows.in_state(query, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Show") end
          end
        end

        filter :person, :text do
          visible false

          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :person, value) end
        end
      end

      view :person do
        show_total true

        empty_state message: dgettext_noop("mishka_gervaz", "No MCP is theirs yet"),
                    icon: "layers"

        columns do
          column :name do
            static true

            requires [
              :id,
              :site_id,
              :key,
              :name,
              :summary,
              :tools,
              :apps,
              :tool_groups,
              :servers,
              :excludes,
              :master_tools,
              :list_mode,
              :reads_only,
              :access,
              :paused_at,
              :archived_at,
              :inserted_at
            ]

            label fn -> dgettext("mishka_gervaz", "MCP") end
          end

          column :site do
            source {:site, :name}
            label fn -> dgettext("mishka_gervaz", "Site") end

            ui do
              type :site
            end
          end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:hub_mcps"
        events ["created", "updated", "destroyed"]

        also MishkaAutomation.HubMcpPerson,
          rows: fn notification -> notification.data.mcp_id end,
          events: ["created", "destroyed"],
          slide_in: true

        also MishkaAutomation.HubClient,
          rows: &HubMcpRows.of_client/1,
          events: ["created", "updated"]

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50

        ui do
          show_total false
        end
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No MCP made here yet"),
                  filtered_message: dgettext_noop("mishka_gervaz", "No MCP matches"),
                  icon: "layers"

      error_state message: dgettext_noop("mishka_gervaz", "The MCPs could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.HubMcpRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
