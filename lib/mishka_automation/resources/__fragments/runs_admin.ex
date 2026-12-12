# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.RunsAdmin do
  @moduledoc """
  The Runs page (#29) of `MishkaAutomation.Run`: the list read, its order and its gervaz table.

  ## The reads

  `:list` reads one site's runs and `:master_list` every site's (a master on All sites). Both take
  the filters of #29 as arguments, `q`, `state`, `project_id`, `by`, `range`, `workflow_id` and
  `extra` (another extension's filters), which add up (`MishkaAutomation.Run.List.filter/2`), and
  load what a row draws (`MishkaAutomation.Run.List.loads/0`). Unless the query is already sorted,
  they sort as #29 orders the list: a run the reader started by hand in the last minute first,
  then the urgent ones (failed in the last day, waiting for a person, running, a wait for its own
  time counted as running), then the rest, newest first (`list_rank`). The page
  reads 14 rows, then 8 more at each "Load older runs" (`MishkaAutomationWeb.Run.TablePages`).

  `:export` and `:master_export` read the runs of a `range` for a runs file
  (`MishkaAutomation.Run.Export`): the same rules, kept by the same filter, but with no row's
  loads and a thousand rows a page (keyset), so the file loads only its own columns and reads a
  day of runs in a few queries.

  ## The table

  The design's rows are `MishkaAutomationWeb.Templates.RunRows`; the page owns its address
  (`MishkaCmsCoreWeb.Live.Admin.UrlNames`) and `url_sync` only reads it. Its `project` is a
  combobox of the projects the reader sees (`MishkaAutomationWeb.Pickers.seen_projects/2`), whose
  pick the page writes into its address (`MishkaAutomationWeb.PageFilters`). The rows follow their runs
  live (`realtime`, prefix `automation:run`): a run that starts slides in at the top, one on screen
  changes in place. One workflow's Runs tab (#56) draws the same table with the `workflow` filter.
  Its `state` filter counts its words (`MishkaAutomation.Run.List.state_counts/2`) after each load
  and each burst of changes, under the other filters, so the Runs page's tiles and the tab's
  segments draw the table's own counts.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Run.Table, as: RunTable

  actions do
    read :list do
      description "Reads one site's runs for the Runs page (#29), filtered by its arguments."
      pagination offset?: true, countable: true, default_limit: 14, required?: false
      argument :q, :string
      argument :state, :string
      argument :project_id, :uuid
      argument :by, :string
      argument :mode, :string
      argument :range, :string
      argument :workflow_id, :uuid
      argument :extra, :map
      prepare MishkaAutomation.Resources.Preparations.RunsList
    end

    read :master_list do
      description "Reads every site's runs for the Runs page (#29): a master on All sites."
      multitenancy :bypass
      pagination offset?: true, countable: true, default_limit: 14, required?: false
      argument :q, :string
      argument :state, :string
      argument :project_id, :uuid
      argument :by, :string
      argument :mode, :string
      argument :range, :string
      argument :workflow_id, :uuid
      argument :extra, :map
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
      prepare MishkaAutomation.Resources.Preparations.RunsList
    end

    read :export do
      description "Reads one site's runs of a range for a runs file (`MishkaAutomation.Run.Export`), a thousand at a time, with none of a row's loads."
      pagination keyset?: true, required?: false, max_page_size: 1_000
      argument :range, :string
      prepare {MishkaAutomation.Resources.Preparations.RunsList, rows?: false}
    end

    read :master_export do
      description "Reads every site's runs of a range for a runs file: a master on All sites."
      multitenancy :bypass
      pagination keyset?: true, required?: false, max_page_size: 1_000
      argument :range, :string
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
      prepare {MishkaAutomation.Resources.Preparations.RunsList, rows?: false}
    end
  end

  aggregates do
    min :card_until, :waits, :until do
      description "When the soonest open decision card of the run ends: the Runs page's waiting tile."
      read_action :cards
      filter expr(kind == :decision and state == :open)
    end
  end

  calculations do
    calculate :list_rank,
              :integer,
              expr(
                cond do
                  started_by_id == ^actor(:id) and started_by_kind == :person and
                      inserted_at > ago(1, :minute) ->
                    0

                  state == :failed and inserted_at > ago(1, :day) ->
                    1

                  state == :waiting and waits_for_person ->
                    2

                  state in [:held, :queued, :running, :waiting] ->
                    3

                  true ->
                    4
                end
              ) do
      public? true

      description "Where the run sits in #29's order: the reader's own just started, then the urgent ones (failed in the last day, waiting for a person, running), then the rest."
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :runs
        route "/admin/dashboard/automation/runs"
        stream_name :runs
      end

      source do
        actions do
          read {:master_list, :list}
          get {:master_list, :list}
        end
      end

      columns do
        column :number do
          static true
          label fn -> dgettext("mishka_gervaz", "Run") end

          requires [
            :id,
            :number,
            :state,
            :held_for,
            :sandbox,
            :mode,
            :asked,
            :steps_done,
            :steps_total,
            :current_step_id,
            :started_by_kind,
            :started_by_label,
            :started_by_id,
            :workflow_id,
            :version_id,
            :definition,
            :site_id,
            :inserted_at,
            :updated_at,
            :finished_at
          ]
        end
      end

      filters do
        filter :q, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :q, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end

            placeholder fn ->
              dgettext("mishka_gervaz", "A workflow, a person's address or a run number…")
            end
          end
        end

        filter :state, :select do
          options &RunTable.state_options/0
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :state, value) end
          counts &MishkaAutomation.Run.List.state_counts/2

          ui do
            label fn -> dgettext("mishka_gervaz", "State") end
            prompt dgettext_noop("mishka_gervaz", "Every state")
          end
        end

        filter :project, :relation do
          resource MishkaAutomation.Project
          display_field &MishkaAutomationWeb.Pickers.seen_project/2
          search_field :name
          mode :search
          load &MishkaAutomationWeb.Pickers.seen_projects/2

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :project_id, value)
          end

          preload do
            master [:site]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "All projects") end
          end
        end

        filter :by, :select do
          options &RunTable.starter_options/0
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :by, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Started by") end
            prompt dgettext_noop("mishka_gervaz", "Anything")
          end
        end

        filter :mode, :select do
          options &RunTable.mode_options/0
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :mode, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "How it ran") end
            prompt dgettext_noop("mishka_gervaz", "Either way")
          end
        end

        filter :range, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :range, value) end
        end

        filter :workflow, :text do
          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :workflow_id, value)
          end
        end

        filter :x, :text do
          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :extra, URI.decode_query(value))
          end
        end
      end

      hooks do
        on_load fn query, state ->
          Ash.Query.load(query, RunTable.loads(state.current_user))
        end

        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:run"

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 14
        max_page_size 50
      end

      data_loader do
        pagination MishkaAutomationWeb.Run.TablePages
      end

      url_sync do
        mode :read_only
        params [:filters, :page_size]
        prefix "rn"
      end

      events do
        relation_filter MishkaAutomationWeb.PageFilters
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No run matches"), icon: "search"

      error_state message: dgettext_noop("mishka_gervaz", "The runs could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.RunRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
