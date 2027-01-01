# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.StepRunAdmin do
  @moduledoc """
  The Recent runs tab of One step type (#63, #35) of `MishkaAutomation.StepRun` as a gervaz table:
  the latest steps of one type the site's runs made, newest first, each with its run's number and
  workflow and how it ended, each opening its run.

  ## The read

  `:of_step_type` reads one site's step runs of the type in its `step_type` argument, a page at a
  time, selecting only what a row draws (never a step's input or output). The run's number, its
  workflow's name and whether it ran in the sandbox come from the calculations `run_number`,
  `workflow_name` and `run_sandbox`, read in the step runs' own query. The page opens for the
  library or the workflow area, so the read is allowed to either, as the page's numbers are
  (`MishkaAutomation.StepType.Page.Numbers`); the site is the person's tenant.

  ## The table

  The mount (`MishkaAutomationWeb.StepType.Tabs.Runs`) gives the `step_type` filter. The table is
  live: a step run publishes `automation:step_run:<site_id>:created|updated`, the page hands those
  to its tables (`MishkaGervaz.Table.Realtime.attach/1`), and gervaz reads each heard row again
  through this read, so a step of another type never enters the table, a new step of this type
  slides in at the top and a running one moves to how it ended, with one read for a burst.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.StepType.UsageCells
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    read :of_step_type do
      description "One site's step runs of a step type, newest first: the One step type page's Recent runs."
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      argument :step_type, :string do
        allow_nil? false
        constraints max_length: 120
      end

      filter expr(type == ^arg(:step_type))

      prepare build(
                select: [:id, :step_id, :state, :run_ms, :inserted_at, :finished_at, :run_id],
                load: [:run_number, :workflow_name, :run_sandbox],
                sort: [inserted_at: :desc, id: :desc]
              )
    end

    read :master_of_step_type do
      description "Every site's step runs of a step type, newest first, each with its site: a master on All sites."
      multitenancy :bypass_all
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      validate {TenantContext, require_master: true}

      argument :step_type, :string do
        allow_nil? false
        constraints max_length: 120
      end

      filter expr(type == ^arg(:step_type))

      prepare build(
                select: [
                  :id,
                  :site_id,
                  :step_id,
                  :state,
                  :run_ms,
                  :inserted_at,
                  :finished_at,
                  :run_id
                ],
                load: [:run_number, :workflow_name, :run_sandbox, site: [:name]],
                sort: [inserted_at: :desc, id: :desc]
              )
    end
  end

  calculations do
    calculate :run_sandbox, :boolean, expr(run.sandbox) do
      public? true
      description "Whether its run ran in the sandbox, read in its own query."
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :step_type_runs
        route "/admin/dashboard/automation/library/steps"
        stream_name :step_type_runs
      end

      source do
        actions do
          read {:master_of_step_type, :of_step_type}
          get {:master_of_step_type, :of_step_type}
          destroy :of_step_type
        end
      end

      columns do
        default_sort inserted_at: :desc, id: :desc

        column :run_number do
          static true
          requires [:run_number, :run_id]
          label fn -> dgettext("mishka_gervaz", "Run") end
          render &UsageCells.run_cell/1

          ui do
            width "90px"
          end
        end

        column :workflow_name do
          static true
          requires [:workflow_name, :step_id, :site]
          label fn -> dgettext("mishka_gervaz", "Workflow") end
          render &UsageCells.step_workflow_cell/1

          ui do
            width "minmax(180px,2fr)"
          end
        end

        column :state do
          static true
          requires [:state, :run_sandbox]
          label fn -> dgettext("mishka_gervaz", "How it ended") end
          render &UsageCells.ended_cell/1
        end

        column :run_ms do
          static true
          requires [:run_ms, :inserted_at, :finished_at]
          label fn -> dgettext("mishka_gervaz", "Took") end
          render &UsageCells.took_cell/1

          ui do
            width "90px"
          end
        end

        column :inserted_at do
          static true
          requires [:inserted_at]
          label fn -> dgettext("mishka_gervaz", "When") end
          render &UsageCells.when_cell/1

          ui do
            width "110px"
          end
        end
      end

      filters do
        filter :step_type, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :step_type, value)
          end
        end
      end

      row do
        path fn record -> Routes.run_path(record.run_id) end
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:step_run"
        events ["created", "updated"]

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50
      end

      url_sync do
        enabled false
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No run used it yet."), icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "Its runs could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
