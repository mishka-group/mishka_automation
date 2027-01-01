# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.BotTeamAdmin do
  @moduledoc """
  The pages' half of `MishkaAutomation.BotTeam` (#38, #58): the teams on the Bots page, their two reads, and the form
  that makes and changes one.

  `:list` reads the teams of one site, `:master_list` those of every site for a master on All sites, by
  name, an archived one last, a page at a time, each with its numbers
  (`MishkaAutomation.Resources.Calculations.BotTeamNumbers`).

  The form changes who a team is. A new one is made with its lead and its budget in one form of its own
  (`MishkaAutomation.Bots.Page.TeamForm`), another lead is picked in another (`MishkaAutomation.Bots.Page.LeadForm`),
  since a bot's own form picks its team and two resources never name each other's form; and its budget
  changes on Trust and budgets, by its own rules.

  The table follows the site's bots (`automation:<site_id>:bots`): a hold, an item or a bot reads its
  team's card again.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomationWeb.Pickers
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @row [:held, :started, :numbers, :tiles, :owner_name, lead: [:name], project: [:name]]

  actions do
    read :list do
      description "The teams of one site by name, an archived one last, with what they hold: the Bots page."
      pagination offset?: true, countable: true, default_limit: 12, required?: false
      prepare build(load: @row, sort: [archived_at: :asc_nils_first, name: :asc, id: :asc])
    end

    read :master_list do
      description "The teams of every site at once: a master on All sites."
      multitenancy :bypass
      pagination offset?: true, countable: true, default_limit: 12, required?: false
      validate {TenantContext, require_master: true}

      prepare build(
                load: [:site | @row],
                sort: [archived_at: :asc_nils_first, name: :asc, id: :asc]
              )
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :bot_teams
        route "/admin/dashboard/automation/bots"
        stream_name :bot_teams
      end

      source do
        actions do
          read {:master_list, :list}
          get {:master_list, :list}
        end

        archive do
          enabled false
        end
      end

      columns do
        column :name do
          static true

          requires [
            :id,
            :site_id,
            :name,
            :job,
            :level,
            :lead_id,
            :owner_id,
            :archived_at,
            :inserted_at
          ]

          label fn -> dgettext("mishka_gervaz", "Team") end
        end
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation"
        events ["bots"]
        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end

        also MishkaAutomation.BotItem do
          events ["bots"]
          rows fn notification -> notification.data.team_id end
        end

        also MishkaAutomation.BotHold do
          events ["bots"]
          rows fn notification -> notification.data.team_id end
        end

        also MishkaAutomation.Bot do
          events ["bots"]
          rows fn notification -> notification.data.team_id end
        end
      end

      pagination do
        type :load_more
        page_size 12
        max_page_size 48
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No team yet"), icon: "users"

      error_state message: dgettext_noop("mishka_gervaz", "The teams could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.BotTeamRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    form do
      identity do
        name :bot_team
      end

      source do
        actions do
          update {:master_edit, :edit}
          read {:master_get, :read}
        end

        access :create, false
      end

      groups do
        group :who do
          fields [
            :site_id,
            :name,
            :job,
            :owner_id,
            :project_id,
            :depth,
            :stuck,
            :held_mail,
            :quiet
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
          show_on :create

          ui do
            span 2
            label &SiteField.label/0
          end
        end

        field :name, :text do
          required true
          max_length 40

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Release desk") end
          end
        end

        field :job, :text do
          required true
          max_length 160

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Its one job") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Answers questions about a release, from the notes.")
            end

            description fn ->
              dgettext("mishka_gervaz", "One job, in a sentence.")
            end
          end
        end

        field :owner_id, :relation do
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.person_label/2
          search_field :email
          mode :search
          load_action :picker_read
          depends_on :site_id
          load &Pickers.people/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Who answers for it") end
            placeholder fn -> dgettext("mishka_gervaz", "You") end
            empty_text fn -> dgettext("mishka_gervaz", "No person of this site matches") end

            description fn ->
              dgettext("mishka_gervaz", "Hears when its budget is spent. Empty: you.")
            end
          end
        end

        field :project_id, :relation do
          resource MishkaAutomation.Project
          display_field :name
          search_field :name
          mode :search
          depends_on :site_id
          load &Page.projects/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "The site's first project") end
            empty_text fn -> dgettext("mishka_gervaz", "No project of this site matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "What its bots spend counts in that project's budget too."
              )
            end
          end
        end

        field :depth, :select do
          default "2"
          options &Page.depth_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "A handoff may go") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Never in a circle. Deeper costs more and is harder to follow."
              )
            end
          end
        end

        field :stuck, :select do
          default "ask"
          options &Page.stuck_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Three wakes on one item with no answer") end
            description fn -> dgettext("mishka_gervaz", "What the bot does then.") end
          end
        end

        field :quiet, :select do
          default "none"
          options &Page.quiet_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Quiet hours") end

            description fn ->
              dgettext("mishka_gervaz", "Schedules do not wake it then. A person still can.")
            end
          end
        end

        field :held_mail, :select do
          default "keep"
          options &Page.held_mail_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "While it is on hold") end

            description fn ->
              dgettext("mishka_gervaz", "What whoever writes to it hears. The message waits.")
            end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        debounce 300
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
