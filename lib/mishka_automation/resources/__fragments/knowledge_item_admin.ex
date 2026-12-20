# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.KnowledgeItemAdmin do
  @moduledoc """
  The Knowledge page's half of `MishkaAutomation.KnowledgeItem` (#239, design board Knowledge):
  "Waiting or failed" in a memory system's drawer, the items of that system (`source`, `"note"`
  for the built-in one, a linked source's key otherwise) that wait for their index job or could
  not be indexed, each with its title, its state and why it failed.

  A failed one has Try again (`:try_again`, indexed again by its job) and Skip (`:skip`, never
  tried again; it leaves every count of open problems), each for a person who manages the
  memories (the resource's policies). The rows are what the person may read of the items of the
  site picked: a master reads the site picked in the head, as on the rest of Knowledge.

  ## Live

  Every change of an item publishes `automation:knowledge_item:<site_id>:changed`, which the rows
  follow: an item that starts to wait slides in, and one that is indexed or skipped leaves.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  @waiting [:stale, :indexing, :failed]
  @button "mk-b2 inline-flex! h-[26px] cursor-pointer items-center rounded-lg border border-[#ecebe6] bg-white px-[9px] text-[11.5px] font-bold text-[#3a382f] [&>.lbl]:inline"
  @danger "mk-b2 inline-flex! h-[26px] cursor-pointer items-center rounded-lg border border-[#f0d5dc] bg-white px-[9px] text-[11.5px] font-bold text-[#a23a52] [&>.lbl]:inline"

  mishka_gervaz do
    table do
      identity do
        name :knowledge_waiting_items
        route "/admin/dashboard/automation/knowledge"
        stream_name :knowledge_waiting_items
      end

      source do
        actions do
          read {:list, :list}
          get {:read, :read}
        end
      end

      columns do
        column :title do
          static true
          requires [:id, :site_id, :source, :title, :state, :failure, :stale_at, :failed_at]
          label fn -> dgettext("mishka_gervaz", "Item") end
        end
      end

      filters do
        filter :system, :text do
          visible false

          apply fn query, value, _assigns ->
            query
            |> Ash.Query.set_argument(:source, value)
            |> Ash.Query.set_argument(:states, @waiting)
          end
        end
      end

      row_actions do
        action :try_again do
          type :update
          action {:master_try_again, :try_again}
          visible fn record, _state -> record.state == :failed end

          ui do
            label fn -> dgettext("mishka_gervaz", "Try again") end
            class @button
          end
        end

        action :skip do
          type :update
          action {:master_skip, :skip}
          visible fn record, _state -> record.state == :failed end

          ui do
            label fn -> dgettext("mishka_gervaz", "Skip") end
            class @danger
          end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:knowledge_item"
        events ["changed"]
        visible fn record, user -> record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 8
        max_page_size 50
      end

      empty_state message: dgettext_noop("mishka_gervaz", "Nothing waits and nothing failed"),
                  icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "The items could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.KnowledgeWaitingItems
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
