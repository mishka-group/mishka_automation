# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.RunEventLog do
  @moduledoc """
  The Control room's log of `MishkaAutomation.RunEvent` (`MishkaAutomation.Run.Log`): its reads,
  and what a line says beside its own fields.

  `:log` reads one site's lines, `:master_log` every site's (a master on All sites), newest first,
  keyset-paged; both keep the lines their arguments name (`MishkaAutomation.Run.Log.filter/2`).

  The calculations are expressions, read in the same query as the lines:

    * `level` and `source`, from the line's kind (the tables of `MishkaAutomation.Run.Log`);
    * `by_person`, whether a person's act wrote it: a run they started by hand, sent back or
      started again, and a card they answered;
    * `run_number`, `workflow_id`, `workflow_name`, `project_id`, `started_by_kind` and `step_id`,
      from its run, the run's workflow and its step run, so a row names them without another read;
      a line of no run takes the workflow and the project it is about.

  ## The filters

  The log's search, "Done by" and (a master on All sites) site are the gervaz filters of its
  table, drawn by `MishkaGervaz.Table.Web.FilterBar` in the look of
  `MishkaAutomationWeb.Templates.EventLog`: the page lists the lines itself (a stream keyed by
  `seq`, paged by keyset), so the table is never drawn. Each filter sets the read's argument of its
  name, as the page's own read does. The site is a combobox over the active sites
  (`MishkaAutomationWeb.Pickers.sites/2`) that searches by name as it is typed and reads 15 at a
  time with "Load more", since a master may hold many sites; empty, it reads every site.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Run.Log
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @errors Log.errors()
  @warns Log.warns()
  @debugs Log.debugs()
  @decision_kinds Log.decision_kinds()
  @step_kinds Log.step_kinds()
  @system_kinds Log.system_kinds()
  @person_kinds Log.person_kinds()
  @answers Log.answer_kinds()

  actions do
    read :log do
      description "One site's lines, newest first, for the Control room's log."
      argument :since, :utc_datetime_usec
      argument :until, :utc_datetime_usec
      argument :level, :string
      argument :levels, {:array, :atom}, constraints: [items: [one_of: Log.levels()]]
      argument :source, :string
      argument :q, :string
      argument :by, :string
      argument :run_id, :uuid
      argument :workflow_id, :uuid
      argument :project_id, :uuid
      argument :started_by, :string
      argument :site_id, :uuid
      prepare MishkaAutomation.Resources.Preparations.EventLog
      pagination keyset?: true, required?: false, default_limit: 40
    end

    read :master_log do
      description "Every site's lines, newest first, for the Control room's log: a master on All sites."
      multitenancy :bypass
      argument :since, :utc_datetime_usec
      argument :until, :utc_datetime_usec
      argument :level, :string
      argument :levels, {:array, :atom}, constraints: [items: [one_of: Log.levels()]]
      argument :source, :string
      argument :q, :string
      argument :by, :string
      argument :run_id, :uuid
      argument :workflow_id, :uuid
      argument :project_id, :uuid
      argument :started_by, :string
      argument :site_id, :uuid
      validate {TenantContext, require_master: true}
      prepare MishkaAutomation.Resources.Preparations.EventLog
      pagination keyset?: true, required?: false, default_limit: 40
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :control_log
        route "/admin/dashboard/automation/control"
        stream_name :control_log
      end

      source do
        actions do
          read {:master_log, :log}
          get {:master_log, :log}
        end
      end

      columns do
        column :message
      end

      filters do
        filter :q, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :q, value) end
        end

        filter :by, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "The engine"), "engine"},
              {dgettext("mishka_gervaz", "A person"), "person"},
              {dgettext("mishka_gervaz", "A coding agent"), "agent"},
              {dgettext("mishka_gervaz", "The system"), "system"}
            ]
          end

          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :by, value) end
        end

        filter :site, :relation do
          restricted true
          resource MishkaCmsCore.Runtime.Site
          mode :search
          display_field :name
          search_field :name
          min_chars 1
          page_size 15
          load &MishkaAutomationWeb.Pickers.sites/2
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :site_id, value) end

          ui do
            placeholder &MishkaAutomationWeb.Control.Page.all_sites/0
            extra %{clearable: true}
          end
        end
      end

      events do
        sanitization MishkaAutomationWeb.Control.SearchText
      end

      presentation do
        template MishkaAutomationWeb.Templates.EventLog
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  calculations do
    calculate :level,
              :atom,
              expr(
                cond do
                  kind in ^@errors -> :error
                  kind in ^@warns -> :warn
                  kind in ^@debugs -> :debug
                  true -> :info
                end
              ) do
      public? true
      constraints one_of: [:debug, :info, :warn, :error]
      description "How serious the line is, from its kind."
    end

    calculate :source,
              :atom,
              expr(
                cond do
                  string_starts_with(kind, "run_") -> :run
                  string_starts_with(kind, "model_") -> :model
                  string_starts_with(kind, "tool_") -> :tool
                  string_starts_with(kind, "agent_") -> :agent
                  string_starts_with(kind, "check_") -> :check
                  string_starts_with(kind, "channel_") -> :channel
                  kind in ^@system_kinds -> :system
                  kind in ^@decision_kinds -> :decision
                  kind in ^@step_kinds -> :step
                  contains(kind, ".") -> :system
                  true -> :step
                end
              ) do
      public? true

      constraints one_of: [
                    :run,
                    :step,
                    :model,
                    :tool,
                    :check,
                    :decision,
                    :channel,
                    :agent,
                    :system
                  ]

      description "What wrote the line, from its kind."
    end

    calculate :by_person,
              :boolean,
              expr(
                kind in ^@person_kinds or
                  (kind in ^@answers and not is_nil(meta["answered_by"])) or
                  (kind == "run_started" and run.started_by_kind == :person)
              ) do
      public? true
      description "Whether a person's act wrote it."
    end

    calculate :run_number, :integer, expr(run.number), public?: true

    calculate :workflow_id,
              :uuid,
              expr(if is_nil(run_id), do: about_workflow_id, else: run.workflow_id),
              public?: true

    calculate :workflow_name,
              :string,
              expr(if is_nil(run_id), do: about_workflow.name, else: run.workflow.name),
              public?: true

    calculate :project_id,
              :uuid,
              expr(
                cond do
                  not is_nil(run_id) -> run.workflow.project_id
                  not is_nil(about_workflow_id) -> about_workflow.project_id
                  true -> about_project_id
                end
              ),
              public?: true

    calculate :started_by_kind, :atom, expr(run.started_by_kind), public?: true
    calculate :step_id, :string, expr(step_run.step_id), public?: true
  end
end
