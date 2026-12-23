# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.EvalSuiteAdmin do
  @moduledoc """
  The table of the Evals page (#329, design board Evals): every suite the person may read, twenty at
  a time (`MishkaAutomation.Resources.Preparations.EvalSuiteList`), drawn by
  `MishkaAutomationWeb.Templates.EvalSuites`. The page owns the address (`?filter=&q=`), which the
  table only reads (`MishkaCmsCoreWeb.Live.Admin.UrlNames`, prefix `es`), and tells it which suites a
  run or a change moved (`MishkaGervaz.Table.Web.Live.touch/3`), so those rows are read again and no
  other.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  @views %{
    "parts" => :parts,
    "failing" => :failing,
    "plugins" => :plugins,
    "workflows" => :workflows
  }

  mishka_gervaz do
    table do
      identity do
        name :eval_suites
        route "/admin/dashboard/automation/evals"
        stream_name :eval_suites
      end

      source do
        actions do
          read {:overview, :overview}
          get {:overview, :overview}
        end

        preload do
          master [:site]
        end
      end

      columns do
        column :name do
          static true

          requires [
            :id,
            :site_id,
            :subject,
            :part,
            :kind,
            :name,
            :proves,
            :bar,
            :stops,
            :runs_on,
            :asked_at,
            :workflow_id
          ]

          label fn -> dgettext("mishka_gervaz", "Suite") end
        end
      end

      filters do
        filter :view, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :view, Map.get(@views, value, :parts))
          end
        end

        filter :q, :text do
          visible false

          apply fn query, value, _assigns ->
            query
            |> Ash.Query.set_argument(:search, value)
            |> Ash.Query.set_argument(:parts, MishkaAutomationWeb.Evals.Words.parts_named(value))
          end
        end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 60

        ui do
          show_total false
        end
      end

      url_sync do
        enabled true
        mode :read_only
        prefix "es"
        params [:filters]
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No suite matches"), icon: "search"

      error_state message: dgettext_noop("mishka_gervaz", "The suites could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.EvalSuites
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
