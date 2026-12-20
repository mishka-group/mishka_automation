# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.EvalRunAdmin do
  @moduledoc """
  The Runs tab of an eval suite's page (#69, #242, design board Suite): the suite's runs, newest
  first, a page at a time, each with when and why it ran, its model, its result, its time and its
  cost (`MishkaAutomationWeb.Templates.EvalRuns`). The page keeps it to its suite (`suite`); a
  row opens its drawer on the page. A run that starts slides in, and its line changes as it
  finishes (`automation:eval_run:<site_id>:changed`).
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    table do
      identity do
        name :eval_runs
        route "/admin/dashboard/automation/evals"
        stream_name :eval_runs
      end

      source do
        actions do
          read {:of_suite, :of_suite}
          get {:read, :read}
        end
      end

      columns do
        column :inserted_at do
          static true

          requires [
            :id,
            :site_id,
            :suite_id,
            :why,
            :state,
            :mode,
            :model,
            :bar,
            :cases,
            :passing,
            :worse,
            :recall_3,
            :recall_10,
            :mrr,
            :passed,
            :words,
            :failure,
            :ms,
            :cost,
            :started_at,
            :finished_at,
            :inserted_at,
            :by
          ]

          label fn -> dgettext("mishka_gervaz", "When") end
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
        prefix "automation:eval_run"
        events ["changed"]
        visible fn record, user -> record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 12
        max_page_size 60
      end

      empty_state message: dgettext_noop("mishka_gervaz", "It has not run yet"), icon: "play"

      error_state message: dgettext_noop("mishka_gervaz", "The runs could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.EvalRuns
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
