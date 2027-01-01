# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.BotAdmin do
  @moduledoc """
  The Bots page's half of `MishkaAutomation.Bot` (#38, #59): the table "All bots", its two reads, and the
  form that makes and changes one.

  ## The reads

  `:list` reads the bots of one site, `:master_list` those of every site for a master on All sites, by
  name, an archived one last, a page at a time, each with its state and its numbers
  (`MishkaAutomation.Resources.Calculations.BotNumbers`, one query a site).

  ## The form

  "New bot", Edit and the Settings tab run `:create` and `:edit`, a master's their twins, in three tabs:
  who it is, what it may use, and when it wakes. A master on All sites picks the site first.

  ## Live

  The table follows the site's bots (`automation:<site_id>:bots`), and an item of a mailbox reads its
  bot's row again.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomationWeb.Pickers
  alias MishkaAutomationWeb.Templates.ToolsPick
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @states %{"awake" => [:awake], "asleep" => [:asleep], "held" => [:paused, :held, :archived]}
  @row [:state, :numbers, team: [:name, :lead_id]]

  actions do
    read :list do
      description "The bots of one site by name, an archived one last, with what they do now: the Bots page."
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare build(load: @row, sort: [archived_at: :asc_nils_first, name: :asc, id: :asc])
    end

    read :master_list do
      description "The bots of every site at once: a master on All sites."
      multitenancy :bypass
      pagination offset?: true, countable: true, default_limit: 20, required?: false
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
        name :bots
        route "/admin/dashboard/automation/bots"
        stream_name :bots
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
            :team_id,
            :name,
            :job,
            :level,
            :paused_at,
            :archived_at,
            :inserted_at
          ]

          label fn -> dgettext("mishka_gervaz", "Bot") end
        end
      end

      filters do
        filter :q, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.filter(
              query,
              contains(name, ^Ash.CiString.new(value)) or contains(job, ^Ash.CiString.new(value))
            )
          end
        end

        filter :state, :text do
          visible false

          apply fn query, value, _assigns ->
            case @states[value] do
              nil -> query
              states -> Ash.Query.filter(query, state in ^states)
            end
          end
        end
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation"
        events ["bots"]
        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end

        also MishkaAutomation.BotItem do
          events ["bots"]
          rows fn notification -> notification.data.bot_id end
        end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 60
      end

      url_sync do
        enabled true
        mode :read_only
        prefix "bo"
        params [:filters]
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No bot yet"), icon: "bot"

      error_state message: dgettext_noop("mishka_gervaz", "The bots could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.BotRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    form do
      identity do
        name :bot
      end

      source do
        actions do
          create {:master_create, :create}
          update {:master_edit, :edit}
          read {:master_get, :read}
        end
      end

      groups do
        group :who do
          fields [
            :site_id,
            :name,
            :job,
            :team_id,
            :words,
            :model_id,
            :fallback_id,
            :persona,
            :owner_id
          ]

          ui do
            columns 2
          end
        end

        group :uses do
          fields [:tools, :level]

          ui do
            columns 2
          end
        end

        group :wakes do
          fields [:schedule, :at_once, :wakes_a_day, :run_minutes, :guest_a_day, :room_a_day]

          ui do
            columns 2
          end
        end
      end

      layout do
        mode :tabs
        navigation :free

        step :who do
          groups [:who]

          ui do
            label fn -> dgettext("mishka_gervaz", "Who it is") end
          end
        end

        step :uses do
          groups [:uses]

          ui do
            label fn -> dgettext("mishka_gervaz", "What it may use") end
          end
        end

        step :wakes do
          groups [:wakes]

          ui do
            label fn -> dgettext("mishka_gervaz", "When it wakes") end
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
            placeholder fn -> dgettext("mishka_gervaz", "Release notes bot") end

            description fn ->
              dgettext("mishka_gervaz", "Shown in chats, on cards and in the activity log.")
            end
          end
        end

        field :job, :text do
          required true
          max_length 160

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Its one narrow job") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Answers what changed in a release, from the notes.")
            end

            description fn ->
              dgettext("mishka_gervaz", "One job, in a sentence. It says no to anything else.")
            end
          end
        end

        field :team_id, :relation do
          resource MishkaAutomation.BotTeam
          display_field :name
          search_field :name
          mode :search
          depends_on :site_id
          load &Page.teams/2
          show_on :create

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Team") end
            placeholder fn -> dgettext("mishka_gervaz", "On its own") end
            empty_text fn -> dgettext("mishka_gervaz", "No team of this site matches") end
          end
        end

        field :words, :textarea do
          max_length 4000

          ui do
            span 2
            rows 5
            label fn -> dgettext("mishka_gervaz", "Its role, in its own words") end

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "What it does, what it never does, and whom it sends people to."
              )
            end
          end
        end

        field :model_id, :relation do
          resource MishkaAutomation.Model
          display_field :name
          search_field :name
          mode :search
          depends_on :site_id
          load &Page.models/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Model") end
            placeholder fn -> dgettext("mishka_gervaz", "The site's default model") end
            empty_text fn -> dgettext("mishka_gervaz", "No model of this site matches") end
          end
        end

        field :fallback_id, :relation do
          resource MishkaAutomation.Model
          display_field :name
          search_field :name
          mode :search
          depends_on :site_id
          visible &Page.own_model?/1
          load &Page.fallbacks/2

          ui do
            label fn -> dgettext("mishka_gervaz", "When that model is down") end
            placeholder fn -> dgettext("mishka_gervaz", "It ends without an answer") end
            empty_text fn -> dgettext("mishka_gervaz", "No other model of this site matches") end

            description fn ->
              dgettext("mishka_gervaz", "One that did not pass Safety answers nothing.")
            end
          end
        end

        field :persona, :text do
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Persona") end
            placeholder fn -> dgettext("mishka_gervaz", "calm and exact") end
            description fn -> dgettext("mishka_gervaz", "A few words about its tone.") end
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
            span 2
            label fn -> dgettext("mishka_gervaz", "Who answers for it") end
            placeholder fn -> dgettext("mishka_gervaz", "You") end
            empty_text fn -> dgettext("mishka_gervaz", "No person of this site matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Hears when it fails or used its wakes of the day. Empty: you."
              )
            end
          end
        end

        field :tools, ToolsPick do
          default ["knowledge.search"]
          show_on :create

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Tools it may call") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only tools you may use yourself. One that only reads runs alone, any other asks a person first. You change each on the page of the bot. Without one it can only think and answer."
              )
            end
          end
        end

        field :level, :select do
          default "2"
          options &Page.level_options/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How much it may do alone") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "At level 1 a person lets each wake go, on a card in Decisions. At level 2 it reads and answers alone. A bot cannot raise its own level."
              )
            end
          end
        end

        field :schedule, :select do
          default ""
          options &Page.schedule_options/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Its own schedule") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "In the site's time zone. It gets its one job as the work."
              )
            end
          end
        end

        field :at_once, :number do
          default 1

          ui do
            label fn -> dgettext("mishka_gervaz", "Runs at once, at most") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "1 to 10. A wake over it waits. One that waits for a person does not count; once answered it goes on in its turn."
              )
            end
          end
        end

        field :wakes_a_day, :number do
          default 30

          ui do
            label fn -> dgettext("mishka_gervaz", "Wakes a day, at most") end

            description fn ->
              dgettext("mishka_gervaz", "1 to 500. After it, what comes waits for the next day.")
            end
          end
        end

        field :run_minutes, :number do
          default 10

          ui do
            label fn -> dgettext("mishka_gervaz", "A run ends after, in minutes") end
            description fn -> dgettext("mishka_gervaz", "1 to 120.") end
          end
        end

        field :guest_a_day, :number do
          default 20

          ui do
            label fn -> dgettext("mishka_gervaz", "Answers a day to one guest, at most") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "1 to 200. A guest writes in a chat and has no account here. After it they hear one fixed sentence."
              )
            end
          end
        end

        field :room_a_day, :number do
          default 200

          ui do
            label fn -> dgettext("mishka_gervaz", "Answers a day in one room, at most") end
            description fn -> dgettext("mishka_gervaz", "1 to 2000, for a room of a chat.") end
          end
        end
      end

      events ToolsPick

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
