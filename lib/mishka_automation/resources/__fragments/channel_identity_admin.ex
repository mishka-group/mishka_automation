# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.ChannelIdentityAdmin do
  @moduledoc """
  The table "Linked people" of the channel page (#60, design board Channel), over
  `MishkaAutomation.ChannelIdentity`: `:list` reads the people of one site by their name in the chat,
  `:master_list` those of every site for a master. The page names the platform in the filter
  `platform`. The table follows the site's chats (`automation:<site_id>:bots`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @load [:account_name, :account_on?, :person_name]
  @sort [name: :asc, id: :asc]

  actions do
    read :list do
      description "The people of the chats of one site who linked their account, by name."
      pagination offset?: true, countable: true, default_limit: 10, required?: false
      prepare build(load: @load, sort: @sort)
    end

    read :master_list do
      description "The people of the chats of every site who linked their account: a master on All sites."
      multitenancy :bypass
      pagination offset?: true, countable: true, default_limit: 10, required?: false
      validate {TenantContext, require_master: true}
      prepare build(load: @load, sort: @sort)
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :channel_people
        route "/admin/dashboard/automation/bots"
        stream_name :channel_people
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
          requires [:id, :site_id, :account_id, :user_id, :external_id, :name, :inserted_at]
          label fn -> dgettext("mishka_gervaz", "Person") end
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

      empty_state message: dgettext_noop("mishka_gervaz", "Nobody is linked yet"), icon: "users"

      error_state message: dgettext_noop("mishka_gervaz", "The people could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.ChannelPeopleRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
