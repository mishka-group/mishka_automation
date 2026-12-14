# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.HubRuleAdmin do
  @moduledoc """
  The hub page's Rules table of `MishkaAutomation.HubRule` (#193): the site's own rules and All
  sites' (locked on a site's page), newest first, searched by tool or line, 20 at a time with
  Show more, live as rules change, and Taken away for the rules taken away
  (`AshArchival`), with Put back.

  Its rows act through the hub page (`{:row_action, event, %{"id" => id}}`): Edit
  (`hub_rule_edit`) and Take away (`hub_rule_ask_remove`) on a rule the person may change
  (`MishkaAutomationWeb.Hub.RuleCells.editable?/2`), Put back (`hub_rule_restore`) on one taken
  away. The page writes each through `MishkaAutomation.ToolChange :rule`.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomationWeb.Hub.RuleCells

  @square "mk-b2 flex! h-[30px] w-[30px] flex-none items-center justify-center rounded-lg border border-[#ecebe6] bg-[#faf9f6] p-0 text-[#5c5a54] [&>.lbl]:sr-only"
  @square_danger "mk-b2 flex! h-[30px] w-[30px] flex-none items-center justify-center rounded-lg border border-[#f0dcd8] bg-[#fdf3f1] p-0 text-[#c0473d] [&>.lbl]:sr-only"

  mishka_gervaz do
    table do
      identity do
        name :hub_rules
        route "/admin/dashboard/automation/hub"
        stream_name :hub_rules
      end

      source do
        actions do
          read {:master_hub_list, :hub_list}
          get {:master_hub_list, :hub_list}
        end

        archive do
          read_action {:master_archived, :archived}
          get_action {:master_archived, :archived}
          restore_action :put_back
          destroy_action :forget
        end
      end

      columns do
        column :tool do
          static true
          requires [:id, :site_id, :tool, :cap, :line, :rule, :archived_at]
          label fn -> dgettext("mishka_gervaz", "Tool") end
          render &RuleCells.tool/1

          ui do
            width "minmax(0,1.4fr)"
          end
        end

        column :cap do
          static true
          requires [:cap]
          label fn -> dgettext("mishka_gervaz", "What it does") end
          render &RuleCells.cap/1

          ui do
            width "130px"
          end
        end

        column :line do
          static true
          requires [:line]
          label fn -> dgettext("mishka_gervaz", "Line") end
          render &RuleCells.line/1

          ui do
            width "minmax(0,1.4fr)"
          end
        end

        column :source do
          static true
          requires [:site_id]
          label fn -> dgettext("mishka_gervaz", "From") end
          render &RuleCells.source/2

          ui do
            width "120px"
          end
        end
      end

      filters do
        filter :q, :text do
          apply fn query, value, _assigns ->
            Ash.Query.filter(query, contains(tool, ^value) or contains(line, ^value))
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "Search by tool or line…") end
          end
        end
      end

      row_actions do
        action :edit do
          type :event
          event "hub_rule_edit"

          visible fn record, state ->
            state.archive_status == :active and RuleCells.editable?(record, state.current_user)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Edit") end
            icon "edit"
            class @square
          end
        end

        action :take_away do
          type :event
          event "hub_rule_ask_remove"

          visible fn record, state ->
            state.archive_status == :active and RuleCells.editable?(record, state.current_user)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Take away") end
            icon "trash"
            class @square_danger
          end
        end

        action :put_back do
          type :event
          event "hub_rule_restore"

          visible fn record, state ->
            state.archive_status == :archived and RuleCells.editable?(record, state.current_user)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Put back") end
            icon "undo"
            class @square
          end
        end
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:hub_rules_rows"
        events ["created", "updated", "destroyed"]

        visible fn record, user ->
          is_nil(user.site_id) or is_nil(record.site_id) or record.site_id == user.site_id
        end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50

        ui do
          show_total false
        end
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No rule here yet"),
                  filtered_message: dgettext_noop("mishka_gervaz", "No rule matches"),
                  icon: "sliders"

      error_state message: dgettext_noop("mishka_gervaz", "The rules could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
