# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.EvalCandidateAdmin do
  @moduledoc """
  "Wait for you" on the Cases tab of a workflow's eval suite (#331): the runs that wait to be read, the
  newest first, each with what it started with and what a person said on its card. The page keeps it to
  its suite (`suite`). A row opens the run's drawer on the page
  (`MishkaAutomationWeb.Templates.EvalCandidates`), where a person says what it is. Every change
  publishes `automation:eval_candidate:<site_id>:changed`, which the rows follow.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    table do
      identity do
        name :eval_candidates
        route "/admin/dashboard/automation/evals"
        stream_name :eval_candidates
      end

      source do
        actions do
          read {:waiting, :waiting}
          get {:read, :read}
        end
      end

      columns do
        column :why do
          static true
          requires [:id, :site_id, :suite_id, :run_id, :why, :state, :inserted_at]
          label fn -> dgettext("mishka_gervaz", "Run") end
        end
      end

      filters do
        filter :suite, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :suite_id, value)
          end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:eval_candidate"
        events ["changed"]
        visible fn record, user -> record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 12
        max_page_size 60
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No run waits"), icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "The runs could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.EvalCandidates
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
