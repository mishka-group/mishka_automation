# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.KnowledgeShareAdmin do
  @moduledoc """
  The Knowledge page's half of `MishkaAutomation.KnowledgeShareRequest` (#235): "Asking to be
  shared wider", the open requests of the site the person may read (a decider every one, anyone
  else their own), the newest first, each with its note, where it came from, where it is now and
  where it asks to go, with Approve and Keep narrow (`MishkaAutomationWeb.Templates.KnowledgeShareRows`).

  ## Live

  Every request kept or answered publishes `automation:knowledge_share:<site_id>:changed`, which
  the list follows: a new one slides in, a decided one leaves.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @shown [
    :asked_by_text,
    :decider_text,
    :note_title,
    :decidable,
    :note_owner_id,
    :note_scope,
    :note_project_name,
    :to_memory_name
  ]

  actions do
    read :open_list do
      description "The open share requests of the person's own site they may read, the newest first, a page at a time."
      filter expr(state == :open)

      prepare build(sort: [inserted_at: :desc, id: :desc], load: @shown)

      pagination offset?: true,
                 countable: true,
                 default_limit: 5,
                 max_page_size: 50,
                 required?: false
    end

    read :master_open_list do
      description "The open share requests of every site, the newest first, a page at a time: a master on All sites."
      multitenancy :bypass_all
      filter expr(state == :open)
      validate {TenantContext, require_master: true}
      prepare build(sort: [inserted_at: :desc, id: :desc], load: @shown)

      pagination offset?: true,
                 countable: true,
                 default_limit: 5,
                 max_page_size: 50,
                 required?: false
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :knowledge_share_requests
        route "/admin/dashboard/automation/knowledge"
        stream_name :knowledge_share_requests
      end

      source do
        actions do
          read {:master_open_list, :open_list}
          get {:master_open_list, :open_list}
        end

        preload do
          master [:site]
        end
      end

      columns do
        column :note_id do
          static true

          requires [
            :id,
            :site_id,
            :note_id,
            :origin,
            :from,
            :to_scope,
            :to_memory_id,
            :why,
            :asked_through,
            :owner_asked,
            :again,
            :inserted_at,
            :asked_by_id,
            :asked_by_text,
            :decider_text,
            :note_title,
            :decidable,
            :note_owner_id,
            :note_scope,
            :note_project_name,
            :to_memory_name
          ]

          label fn -> dgettext("mishka_gervaz", "Note") end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:knowledge_share"
        events ["changed"]
        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 5
        max_page_size 50
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No request is open"), icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "The requests could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.KnowledgeShareRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
