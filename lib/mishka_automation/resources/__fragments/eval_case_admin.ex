# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.EvalCaseAdmin do
  @moduledoc """
  The Cases tab of an eval suite's page (#69, #242, design board Suite): the suite's cases, a
  page at a time, each with its question, its grader, where it comes from, whether it is held
  back, and its newest result. The page keeps it to its suite (`suite`) and drives which ones
  show (`show`: `failing`, `passing`, `held`) and a word (`q`) from its own address
  (`MishkaCmsCoreWeb.Live.Admin.UrlNames`, prefix `ec`).

  A row opens its drawer on the page (`MishkaAutomationWeb.Templates.EvalCases`); Hold it back
  and Use it again (`:hold`, `:master_hold`) and Remove (`:remove`, `:master_remove`, a case
  written by hand only) are for a person who manages Knowledge's memories (the resource's
  policies). Every change of a case publishes `automation:eval_case:<site_id>:changed`, which
  the rows follow.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    table do
      identity do
        name :eval_cases
        route "/admin/dashboard/automation/evals"
        stream_name :eval_cases
      end

      source do
        actions do
          read {:of_suite, :of_suite}
          get {:read, :read}
        end
      end

      columns do
        column :name do
          static true

          requires [
            :id,
            :site_id,
            :suite_id,
            :name,
            :input,
            :expect,
            :grader,
            :within,
            :origin,
            :source,
            :held,
            :memory_id,
            :inserted_at,
            :last_result,
            :memory
          ]

          label fn -> dgettext("mishka_gervaz", "Case") end
        end
      end

      filters do
        filter :suite, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :suite_id, value)
          end
        end

        filter :show, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :filter, MishkaAutomation.EvalCase.shown(value))
          end
        end

        filter :q, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :search, value) end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:eval_case"
        events ["changed"]
        visible fn record, user -> record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 12
        max_page_size 60
      end

      url_sync do
        enabled true
        mode :read_only
        prefix "ec"
        params [:filters]
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No case here"), icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "The cases could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.EvalCases
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
