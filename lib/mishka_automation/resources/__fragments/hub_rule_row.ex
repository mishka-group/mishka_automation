# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.HubRuleRow do
  @moduledoc """
  One row of a Rules table (`MishkaAutomation.HubSiteRule`, `MishkaAutomation.HubRowRule`), as
  `MishkaAutomation.Hub.RuleRows` answers it from memory (no table, read in the site's context),
  and the columns and the search their tables draw it with.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Hub.RuleCells

  mishka_gervaz do
    table do
      columns do
        default_sort position: :asc

        column :tool do
          static true
          requires [:id, :kind, :tool, :count, :alone, :position]
          label fn -> dgettext("mishka_gervaz", "Tool") end
          render &RuleCells.tool/2

          ui do
            width "minmax(0,1.3fr)"
          end
        end

        column :cap do
          static true
          requires [:cap, :kind]
          label fn -> dgettext("mishka_gervaz", "What it does") end
          render &RuleCells.cap/1

          ui do
            width "120px"
          end
        end

        column :line do
          static true
          requires [:line, :kind, :parts]
          label fn -> dgettext("mishka_gervaz", "Why") end
          render &RuleCells.line/1

          ui do
            width "minmax(0,1.5fr)"
          end
        end

        column :from do
          static true
          requires [:from, :source, :site_name, :locked, :mine, :kind]
          label fn -> dgettext("mishka_gervaz", "Where from") end
          render &RuleCells.source/1

          ui do
            width "120px"
          end
        end
      end

      filters do
        filter :q, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :q, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "Search by tool or why…") end
          end
        end
      end
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :rule_id, :string, public?: true
    attribute :position, :integer, public?: true
    attribute :kind, :atom, public?: true
    attribute :tool, :string, public?: true
    attribute :cap, :atom, public?: true
    attribute :line, :string, public?: true
    attribute :from, :atom, public?: true
    attribute :site_name, :string, public?: true
    attribute :source, :atom, public?: true
    attribute :mine, :boolean, public?: true
    attribute :locked, :boolean, public?: true
    attribute :editable, :boolean, public?: true
    attribute :alone, :boolean, public?: true
    attribute :count, :integer, public?: true
    attribute :parts, :term, public?: true
  end
end
