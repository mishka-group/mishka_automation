# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.ChannelLinkCodeAdmin do
  @moduledoc """
  The form "Make a link code for <platform>" of the channel page (#60), over
  `MishkaAutomation.ChannelLinkCode` `:make`. The page opens it with the `accounts` to pick from, the `site_id`
  and the first choices in its `defaults` (`share?`: whether they may make one for whoever has it, `no_mail`: why
  the site can send none), and shows the code of the saved row once.

  And its table "Codes that wait": `:list` reads the codes of one site that still work, `:master_list` those of every
  site for a master, the one that ends first on top. A code somebody got with one for whoever has it is not listed: it
  ends with that one. The page names the platform in the filter `platform`.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomationWeb.Channels.PeoplePicker
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @load [:account_name, :person_name, :maker_name]
  @sort [until: :asc, id: :asc]

  actions do
    read :list do
      description "The link codes of one site that still work, the one that ends first on top."
      pagination offset?: true, countable: true, default_limit: 10, required?: false
      filter expr(is_nil(used_at) and until > now() and is_nil(through_id))
      prepare build(load: @load, sort: @sort)
    end

    read :master_list do
      description "The link codes of every site that still work: a master on All sites."
      multitenancy :bypass
      pagination offset?: true, countable: true, default_limit: 10, required?: false
      validate {TenantContext, require_master: true}
      filter expr(is_nil(used_at) and until > now() and is_nil(through_id))
      prepare build(load: @load, sort: @sort)
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :channel_codes
        route "/admin/dashboard/automation/bots"
        stream_name :channel_codes
      end

      source do
        actions do
          read {:master_list, :list}
          get {:master_list, :list}
        end
      end

      columns do
        column :until do
          static true

          requires [
            :id,
            :site_id,
            :account_id,
            :user_id,
            :made_by_id,
            :uses,
            :used,
            :until,
            :inserted_at
          ]

          label fn -> dgettext("mishka_gervaz", "Code") end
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
        page_size 10
        max_page_size 60
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No code waits to be used."),
                  icon: "link"

      error_state message: dgettext_noop("mishka_gervaz", "The codes could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.ChannelCodeRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    form do
      identity do
        name :channel_link_code
      end

      source do
        actions do
          create {:master_make, :make}
          read {:master_read, :read}
        end

        access :update, false
      end

      fields do
        field :account_id, :select do
          required true
          options fn state -> state.defaults[:accounts] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Account") end
          end
        end

        field :whom, :choice_cards do
          virtual true
          default "one"
          options &PeoplePicker.whom/0
          visible &PeoplePicker.shares?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "For whom") end
          end
        end

        field :user_id, :relation do
          required true
          visible &PeoplePicker.one?/1
          resource MishkaCmsCore.Accounts.User
          display_field &MishkaAutomationWeb.Pickers.person_label/2
          search_field :email
          mode :search
          load_action :read
          load &PeoplePicker.of_site/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Person") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by name or address") end
            empty_text fn -> dgettext("mishka_gervaz", "Nobody of this site matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Yourself, or somebody who may do no more on this site than you."
              )
            end
          end
        end

        field :uses, :select do
          virtual true
          default "5"
          visible &PeoplePicker.any?/1

          options fn _state ->
            [
              {dgettext("mishka_gervaz", "1 person"), "1"},
              {dgettext("mishka_gervaz", "5 people"), "5"},
              {dgettext("mishka_gervaz", "20 people"), "20"},
              {dgettext("mishka_gervaz", "100 people"), "100"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "How many people") end
          end
        end

        field :minutes, :select do
          virtual true
          default "15"

          options fn _state ->
            [
              {dgettext("mishka_gervaz", "15 minutes"), "15"},
              {dgettext("mishka_gervaz", "1 hour"), "60"},
              {dgettext("mishka_gervaz", "24 hours"), "1440"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "It ends after") end
          end
        end

        field :email, :toggle do
          virtual true
          default false
          visible &PeoplePicker.one?/1
          readonly &PeoplePicker.no_mail?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Send it by email too") end
            description &PeoplePicker.mail_text/1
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
  end
end
