# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.FindingAdmin do
  @moduledoc """
  "Findings" on Checks and learning (#337): what the checks of a site's workflows found, a page at a
  time, a master on All sites with each one's site. The page keeps it to what is new, known, fixed or ended
  (`seen`), to one check (`check`), one pack (`pack`) and one workflow (`workflow`). A row opens the finding's drawer
  (`finding_open`), where a person marks it as known. Every change publishes
  `automation:finding:<site_id>:changed`, which the rows follow.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    table do
      identity do
        name :check_findings
        route "/admin/dashboard/automation/checks"
        stream_name :check_findings
      end

      source do
        actions do
          read {:master_rows, :rows}
          get {:master_rows, :rows}
        end
      end

      columns do
        column :said do
          static true
          label fn -> dgettext("mishka_gervaz", "Finding") end
        end
      end

      filters do
        filter :seen, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :seen, value)
          end
        end

        filter :check, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :check, value)
          end
        end

        filter :pack, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :pack, value)
          end
        end

        filter :workflow, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :workflow_id, value)
          end
        end

        filter :run, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :run_id, value)
          end
        end

        filter :q, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :q, value)
          end
        end
      end

      row do
        event "finding_open"
        payload fn record -> %{id: record.id} end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:finding"
        events ["changed"]

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 60
      end

      url_sync do
        enabled false
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No finding"), icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "The findings could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.CheckFindings
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
