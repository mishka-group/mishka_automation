# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.BotToolAdmin do
  @moduledoc """
  The pages' half of `MishkaAutomation.BotTool` (#59): "Tools it may call" on a bot's page, a row a tool with its
  policy and how often the bot called it today, and the reads behind it.

  The table follows the site's bots (`automation:<site_id>:bots`), so a tool given elsewhere shows as it comes.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  require Ash.Query

  @row [:calls_today, :given_by_name]

  actions do
    read :list do
      description "The tools of the bots of one site by name, with how often each was called today: a bot's page."
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare build(load: @row, sort: [name: :asc, id: :asc])
    end

    read :master_list do
      description "The tools of the bots of every site: a master on All sites."
      multitenancy :bypass
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      validate {TenantContext, require_master: true}
      prepare build(load: @row, sort: [name: :asc, id: :asc])
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :bot_tools
        route "/admin/dashboard/automation/bots"
        stream_name :bot_tools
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
          requires [:id, :site_id, :bot_id, :name, :policy, :why, :given_by_id, :inserted_at]
          label fn -> dgettext("mishka_gervaz", "Tool") end
        end
      end

      filters do
        filter :bot, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.filter(query, bot_id == ^value) end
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
        max_page_size 40
      end

      empty_state message: dgettext_noop("mishka_gervaz", "It has no tool"), icon: "plug"

      error_state message: dgettext_noop("mishka_gervaz", "The tools could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.BotToolRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
