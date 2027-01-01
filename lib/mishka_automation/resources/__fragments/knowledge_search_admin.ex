# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.KnowledgeSearchAdmin do
  @moduledoc """
  The Knowledge page's half of `MishkaAutomation.KnowledgeSearch` (#233): "Read by runs today",
  the searches run steps made today, on the site's clock, the last first, each with its workflow, its step, how
  many notes it found and when.

  One row is one search of a step, not one note it read: the board's row says "3 notes" for a
  step, which is the search's `hits`; what each note was is in the run's own record
  (`MishkaAutomation.KnowledgeRead`, the run page). The rows are what the person may read of
  them (the resource's policies).

  ## Live

  Every search kept publishes `automation:knowledge_search:<site_id>:logged`, which the list
  follows: a new one slides in at the top.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Preparations.OfToday
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    read :runs_today do
      description "The searches run steps of the person's own site made today, on the site's clock, the last first, a page at a time."
      filter expr(not is_nil(run_id))
      prepare OfToday
      prepare build(sort: [inserted_at: :desc, id: :desc], load: [run: [:workflow]])

      pagination offset?: true,
                 countable: true,
                 default_limit: 5,
                 max_page_size: 50,
                 required?: false
    end

    read :master_runs_today do
      description "The same over every site, today on the clock of the page: a master on All sites."
      multitenancy :bypass_all
      filter expr(not is_nil(run_id))
      validate {TenantContext, require_master: true}
      prepare OfToday
      prepare build(sort: [inserted_at: :desc, id: :desc], load: [run: [:workflow]])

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
        name :knowledge_runs_today
        route "/admin/dashboard/automation/knowledge"
        stream_name :knowledge_runs_today
      end

      source do
        actions do
          read {:master_runs_today, :runs_today}
          get {:master_read, :read}
        end

        preload do
          master [:site]
        end
      end

      columns do
        column :step_id do
          static true
          requires [:id, :site_id, :run_id, :step_id, :hits, :inserted_at, :run]
          label fn -> dgettext("mishka_gervaz", "Step") end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:knowledge_search"
        events ["logged"]

        visible fn record, user ->
          (is_nil(user.site_id) or record.site_id == user.site_id) and not is_nil(record.run_id)
        end
      end

      pagination do
        type :load_more
        page_size 5
        max_page_size 50
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No run read Knowledge today"),
                  icon: "book"

      error_state message: dgettext_noop("mishka_gervaz", "The reads could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.KnowledgeRunReads
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
