# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.ChannelRoomAdmin do
  @moduledoc """
  The channel page's half of `MishkaAutomation.ChannelRoom` (#60, design board Channel): the table
  "Rooms" and the form "Room: <its name>".

  `:list` reads the rooms of one site by name, one the account was taken out of last, `:master_list`
  those of every site for a master. The page names the platform in the filter `platform`.

  The form runs `:arrange`: which team or bot lives there, how an answer goes out, whether it hears only
  what is meant for it, whether it shows the decision cards of the site, who may start a workflow from
  it, and whether the room is held.

  The table follows the site's chats (`automation:<site_id>:bots`), so a room appears with the first
  thing heard in it.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Channels.Rules
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @sort [out_at: :asc_nils_first, name: :asc, id: :asc]

  actions do
    read :list do
      description "The rooms of the chat accounts of one site by name, one the account left last."
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare build(load: [:account_name, :account_rules, :account_on?, :lives_here], sort: @sort)
    end

    read :master_list do
      description "The rooms of the chat accounts of every site: a master on All sites."
      multitenancy :bypass
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      validate {TenantContext, require_master: true}
      prepare build(load: [:account_name, :account_rules, :account_on?, :lives_here], sort: @sort)
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :channel_rooms
        route "/admin/dashboard/automation/bots"
        stream_name :channel_rooms
      end

      source do
        actions do
          read {:master_list, :list}
          get {:master_list, :list}
        end
      end

      columns do
        column :name do
          static true

          requires [
            :id,
            :site_id,
            :account_id,
            :external_id,
            :name,
            :kind,
            :seen_at,
            :out_at,
            :mentions_only?,
            :cards?,
            :work,
            :reply,
            :team_id,
            :bot_id,
            :paused_at,
            :inserted_at
          ]

          label fn -> dgettext("mishka_gervaz", "Room") end
        end
      end

      filters do
        filter :platform, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.filter(query, account.platform == ^value)
          end
        end
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation"
        events ["bots"]
        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 60
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No room yet"), icon: "hash"

      error_state message: dgettext_noop("mishka_gervaz", "The rooms could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.ChannelRoomRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    form do
      identity do
        name :channel_room
      end

      source do
        actions do
          update {:master_arrange, :arrange}
          read {:master_read, :read}
        end

        access :create, false
      end

      fields do
        field :team_id, :relation do
          resource MishkaAutomation.BotTeam
          display_field :name
          search_field :name
          mode :search
          load &Page.teams/2

          ui do
            label fn -> dgettext("mishka_gervaz", "The team that lives here") end
            placeholder fn -> dgettext("mishka_gervaz", "No team") end
            empty_text fn -> dgettext("mishka_gervaz", "No team of this site matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "One team for a room. What is written here lands in its mailbox."
              )
            end
          end
        end

        field :bot_id, :relation do
          resource MishkaAutomation.Bot
          display_field :name
          search_field :name
          mode :search
          load &Page.bots/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Or one bot alone") end
            placeholder fn -> dgettext("mishka_gervaz", "No bot") end
            empty_text fn -> dgettext("mishka_gervaz", "No bot of this site matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Instead of a team. With neither, only a workflow answers here."
              )
            end
          end
        end

        field :mentions_only?, :toggle do
          ui do
            label fn -> dgettext("mishka_gervaz", "Only answer when it is mentioned") end

            description fn ->
              dgettext("mishka_gervaz", "In a busy channel this keeps it quiet.")
            end
          end
        end

        field :cards?, :toggle do
          ui do
            label fn -> dgettext("mishka_gervaz", "Show the decision cards of this site here") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Everybody in the room reads them. A linked person answers one there, a risky one only in the admin."
              )
            end
          end
        end

        field :work, :select do
          default ""

          options fn state ->
            roles? = (Map.get(state, :defaults) || %{})[:roles?] == true

            [
              {dgettext("mishka_gervaz", "As its account says"), ""}
              | Enum.map(Rules.people(roles?), &{Rules.label(&1), &1})
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Who may start a workflow from here") end

            description fn ->
              dgettext("mishka_gervaz", "Never more people than its account lets.")
            end
          end
        end

        field :reply, :select do
          default ""

          options fn _state ->
            [
              {dgettext("mishka_gervaz", "As its account says"), ""}
              | Enum.map(Rules.replies(), &{Rules.label(&1), &1})
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Replying here") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "An answer to the message that asked. A room can be stricter than its platform, never looser. A channel asks first until you pick."
              )
            end
          end
        end

        field :paused, :toggle do
          virtual true
          derive_value fn record -> not is_nil(record.paused_at) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Pause this room") end

            description fn ->
              dgettext("mishka_gervaz", "Messages are kept, and read when it is on again.")
            end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
