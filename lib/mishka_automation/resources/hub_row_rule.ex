# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubRowRule do
  @moduledoc """
  The Rules tab's one table on an MCP's page and on a key's or sign-in's page (#193): the row's
  own rules first, then the locked ones that hold on it as well (the site's, All sites' and the
  extensions'), folded under one row that opens them, with tabs that count each place and a
  search by tool or line. It is `MishkaAutomation.HubSiteRule`'s table for one row, read from the
  same `MishkaAutomation.Hub.RuleRows`.

  The page gives the row as the fixed filter `scope`: `"mcp:<site id>:<key>"` (no site id for
  every site's built-in MCP) or `"key:<id>"`. A reader who may not read that row reads none.

  Its own rules act through the page (`{:row_action, event, %{"id" => id}}`,
  `MishkaAutomationWeb.Hub.RowRules.act/4`): Edit (`hub_row_rule_edit`) and Take away
  (`hub_row_rule_ask_remove`, it archives, the page asks why), and under Archived Restore
  (`hub_row_rule_restore`) and Delete permanently (`hub_row_rule_ask_permanent_destroy`).
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    primary_read_warning?: false

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.RuleRows
  alias MishkaAutomationWeb.Hub.RuleCells

  @square "mk-b2 flex! h-[30px] w-[30px] flex-none items-center justify-center rounded-lg border border-[#ecebe6] bg-[#faf9f6] p-0 text-[#5c5a54] [&>.lbl]:sr-only"
  @square_danger "mk-b2 flex! h-[30px] w-[30px] flex-none items-center justify-center rounded-lg border border-[#f0dcd8] bg-[#fdf3f1] p-0 text-[#c0473d] [&>.lbl]:sr-only"

  mishka_gervaz do
    table do
      identity do
        name :hub_row_rules
        route "/admin/dashboard/automation/hub"
        stream_name :hub_row_rules
      end

      source do
        read_in_process true

        actions do
          read :read
          get :read
          destroy :read
        end
      end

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
          requires [:from, :source, :locked, :mine, :kind]
          label fn -> dgettext("mishka_gervaz", "Where from") end
          render &RuleCells.source/1

          ui do
            width "120px"
          end
        end
      end

      filters do
        filter :from, :tabs do
          options fn ->
            [
              {dgettext("mishka_gervaz", "Its own"), "own"},
              {dgettext("mishka_gervaz", "This site"), "site"},
              {dgettext("mishka_gervaz", "All sites"), "all_sites"},
              {dgettext("mishka_gervaz", "Extensions"), "extension"},
              {dgettext("mishka_gervaz", "Archived"), "taken_away"}
            ]
          end

          include_all "All"
          style :segments
          counts &__MODULE__.counts/2

          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :from, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Where from") end
          end
        end

        filter :q, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :q, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "Search by tool or why…") end
          end
        end

        filter :scope, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :scope, value) end
        end

        filter :open, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :open, value) end
        end
      end

      row_actions do
        action :edit do
          type :event
          event "hub_row_rule_edit"
          visible fn record, _state -> record.editable and record.from != :taken_away end

          ui do
            label fn -> dgettext("mishka_gervaz", "Edit") end
            icon "edit"
            class @square
          end
        end

        action :take_away do
          type :event
          event "hub_row_rule_ask_remove"
          visible fn record, _state -> record.editable and record.from != :taken_away end

          ui do
            label fn -> dgettext("mishka_gervaz", "Take away") end
            icon "trash"
            class @square_danger
          end
        end

        action :put_back do
          type :event
          event "hub_row_rule_restore"
          visible fn record, _state -> record.editable and record.from == :taken_away end

          ui do
            label fn -> dgettext("mishka_gervaz", "Restore") end
            icon "undo"
            class @square
          end
        end

        action :permanent_destroy do
          type :event
          event "hub_row_rule_ask_permanent_destroy"
          visible fn record, _state -> record.editable and record.from == :taken_away end

          ui do
            label fn -> dgettext("mishka_gervaz", "Delete permanently") end
            icon "trash"
            class @square_danger
          end
        end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50

        ui do
          show_total false
        end
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No rule of its own yet"),
                  filtered_message: dgettext_noop("mishka_gervaz", "No rule matches"),
                  icon: "sliders"

      error_state message: dgettext_noop("mishka_gervaz", "The rules could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      row do
        class do
          possible [RuleCells.fold_row()]
          apply &RuleCells.row_class/1
        end
      end

      url_sync do
        enabled false
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "Every rule that holds on one MCP or key the actor may read, its own first."
      primary? true
      argument :scope, :string
      argument :from, :string
      argument :q, :string
      argument :open, :string

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: 20,
                 max_page_size: 50

      prepare fn query, context ->
        rows =
          query
          |> Ash.Query.get_argument(:scope)
          |> __MODULE__.scope()
          |> RuleRows.rows(context.actor,
            from: query |> Ash.Query.get_argument(:from) |> __MODULE__.from(),
            q: Ash.Query.get_argument(query, :q),
            open: Ash.Query.get_argument(query, :open) == "true"
          )
          |> Enum.map(&struct(__MODULE__, &1))

        Ash.DataLayer.Simple.set_data(query, rows)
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
    attribute :source, :atom, public?: true
    attribute :mine, :boolean, public?: true
    attribute :locked, :boolean, public?: true
    attribute :editable, :boolean, public?: true
    attribute :alone, :boolean, public?: true
    attribute :count, :integer, public?: true
    attribute :parts, :term, public?: true
  end

  @froms ~w(own site all_sites extension taken_away)

  @doc "The tab value `value` as a `MishkaAutomation.Hub.RuleRows` `from`, nil for every rule."
  @spec from(String.t() | nil) :: RuleRows.from()
  def from(value) when value in @froms, do: String.to_existing_atom(value)
  def from(_all), do: nil

  @doc "The fixed filter `scope` as a `MishkaAutomation.Hub.RuleRows` scope; none reads no row."
  @spec scope(String.t() | nil) :: RuleRows.scope() | nil
  def scope("key:" <> id), do: {:key, id}

  def scope("mcp:" <> rest) do
    case String.split(rest, ":", parts: 2) do
      ["", key] -> {:mcp, nil, key}
      [site_id, key] -> {:mcp, site_id, key}
      _bad -> nil
    end
  end

  def scope(_none), do: nil

  @doc "How many rules each tab shows, for the tabs filter (`MishkaAutomation.Hub.RuleRows.counts/3`)."
  @spec counts(Ash.Query.t(), map()) :: map()
  def counts(_query, context) do
    user = context[:current_user]
    values = context[:filter_values] || %{}

    case scope(values[:scope]) do
      nil -> %{}
      scope -> RuleRows.counts(scope, user, values[:q])
    end
  end
end
