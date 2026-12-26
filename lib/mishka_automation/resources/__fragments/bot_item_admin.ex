# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.BotItemAdmin do
  @moduledoc """
  The pages' half of `MishkaAutomation.BotItem` (#59, #58): a bot's mailbox and wakes and a team's, one table with three
  views (`view`: `mail`, every item, `wakes`, those a bot woke for, or `folder`, one folder of a team's mailbox,
  `MishkaAutomation.BotItem.in_folder/3`), and the form of the "Talk to it" window.

  `:list` reads the items of one site, `:master_list` those of every site for a master on All sites, the
  newest first. The page sends the bot in the filter `bot`.

  The table follows the site's bots: an item that comes, is taken or is answered moves in place.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.BotItem
  alias MishkaAutomation.Bots.Page
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @row [
    :asks,
    :undelivered,
    :card_id,
    :from_name,
    :bot_name,
    :hander_name,
    :answered_by_name,
    :person_has_it
  ]

  calculations do
    calculate :from_name,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :from_id} do
      public? true
      description "Who wrote it, as the reader may read them."
    end

    calculate :answered_by_name,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :answered_by_id} do
      public? true
      description "Who answered it in the bot's place, as the reader may read them."
    end

    calculate :person_has_it,
              :boolean,
              expr(
                exists(
                  MishkaAutomation.BotTalk,
                  bot_id == parent(bot_id) and key == parent(talk)
                )
              ) do
      public? true
      description "Whether a person has its talk, so the bot is silent in it."
    end

    calculate :bot_name, :string, expr(bot.name) do
      public? true
      description "The bot that holds it."
    end

    calculate :hander_name, :string, expr(parent.bot.name) do
      description "The bot that handed it on, for a part of another item."
    end

    calculate :asks, :boolean, expr(exists(run.waits, kind == :decision and state == :open)) do
      description "Whether its run waits for a person now."
    end

    calculate :undelivered,
              :boolean,
              expr(
                state == :answered and not is_nil(event_key) and
                  exists(
                    MishkaAutomation.ChannelDelivery,
                    state in [:failed, :uncertain] and
                      fragment("?::text = ?", room_id, parent(room)) and
                      fragment("starts_with(?, 'bot:' || ?::text || ':')", key, parent(id))
                  )
              ) do
      public? true
      description "Whether the chat did not take its answer."
    end

    calculate :card_id,
              :uuid,
              expr(
                first(run.waits,
                  field: :id,
                  query: [filter: kind == :decision and state == :open],
                  multitenancy: :bypass
                )
              ) do
      description "The card its run waits on, for a reader who may read that card."
    end
  end

  actions do
    read :list do
      description "The items of the bots of one site the person may read, the newest first."
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare build(load: @row, sort: [id: :desc])
    end

    read :master_list do
      description "The items of the bots of every site: a master on All sites."
      multitenancy :bypass
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      validate {TenantContext, require_master: true}
      prepare build(load: @row, sort: [id: :desc])
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :bot_items
        route "/admin/dashboard/automation/bots"
        stream_name :bot_items
      end

      source do
        actions do
          read {:master_list, :list}
          get {:master_list, :list}
        end
      end

      columns do
        column :text do
          static true

          requires [
            :id,
            :site_id,
            :bot_id,
            :from_id,
            :run_id,
            :text,
            :kind,
            :state,
            :wake,
            :not_before,
            :put_off_by,
            :team_id,
            :talk,
            :room,
            :guest,
            :guest_name,
            :times,
            :limit,
            :trail,
            :answered_by_id,
            :taken_at,
            :ended_at,
            :answer,
            :sources,
            :note,
            :cost,
            :inserted_at
          ]

          label fn -> dgettext("mishka_gervaz", "Item") end
        end
      end

      filters do
        filter :bot, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.filter(query, bot_id == ^value) end
        end

        filter :team, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.filter(query, team_id == ^value) end
        end

        filter :folder, :text do
          visible false

          apply fn query, value, assigns ->
            BotItem.in_folder(query, value, assigns.current_user.site_id)
          end
        end

        filter :kind, :text do
          visible false

          apply fn
            query, "question", _assigns -> Ash.Query.filter(query, kind == :question)
            query, "work", _assigns -> Ash.Query.filter(query, kind == :work)
            query, "rule", _assigns -> Ash.Query.filter(query, kind == :rule)
            query, "handoff", _assigns -> Ash.Query.filter(query, kind == :handoff)
            query, _every, _assigns -> query
          end
        end

        filter :q, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.filter(query, contains(text, ^Ash.CiString.new(value)))
          end
        end

        filter :view, :text do
          visible false

          apply fn
            query, "wakes", _assigns -> Ash.Query.filter(query, not is_nil(taken_at))
            query, _mail, _assigns -> query
          end
        end

        filter :result, :text do
          visible false

          apply fn
            query, result, _assigns when result in ["asked", "stopped"] ->
              MishkaAutomation.BotItem.wakes(query, result)

            query, _all, _assigns ->
              query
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

      url_sync do
        enabled true
        mode :read_only
        prefix "bi"
        params [:filters]
      end

      empty_state message: dgettext_noop("mishka_gervaz", "Its mailbox is empty"), icon: "inbox"

      error_state message: dgettext_noop("mishka_gervaz", "The mailbox could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.BotItems
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    form do
      identity do
        name :bot_item
      end

      source do
        actions do
          create {:master_say, :say}
          read {:master_list, :read}
        end

        access :update, false
      end

      groups do
        group :said do
          fields [:site_id, :bot_id, :text, :kind, :wake]
        end
      end

      fields do
        field :site_id, :hidden do
          restricted true
        end

        field :bot_id, :hidden

        field :text, :textarea do
          required true
          max_length 600

          ui do
            rows 5
            label fn -> dgettext("mishka_gervaz", "Your message") end

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "What changed in the last release for people who upgrade?"
              )
            end
          end
        end

        field :kind, :choice_cards do
          default "question"
          options &Page.kind_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "What is it?") end
          end
        end

        field :wake, :toggle do
          default true

          ui do
            label fn -> dgettext("mishka_gervaz", "Wake it now") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Off: it reads the message when something else wakes it."
              )
            end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
