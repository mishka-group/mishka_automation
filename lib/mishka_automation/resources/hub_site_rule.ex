# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubSiteRule do
  @moduledoc """
  The hub page's one rules table (#193): every rule that holds on the reader's site (on All sites,
  a master's own and every site's, each with its site; the Site filter shows what holds on one), the site's own first and the locked ones folded under one row that
  opens them, with tabs that count each place a rule comes from (This site, All sites,
  Extensions, and Archived for the rules taken away, in the words of the CMS's archived lists), a
  search by tool or line, 20 rows at a time.

  It keeps nothing: its read (`Ash.DataLayer.Simple`) takes its rows from
  `MishkaAutomation.Hub.RuleRows` in the LiveView's own process (gervaz's `read_in_process`): the
  rules from memory, the taken-away ones in one query when that tab is open. The kept rules
  themselves are `MishkaAutomation.HubRule`. The page reads the table again when the rules change
  (`{:hub_rules, site_id, source}`).

  Its rows act through the hub page (`{:row_action, event, %{"id" => id}}`): Edit
  (`hub_rule_edit`) and Take away (`hub_rule_ask_remove`, it archives) on a rule the reader may
  change; Restore (`hub_rule_restore`) and Delete permanently (`hub_rule_ask_permanent_destroy`)
  on an archived one, for a site's admin on their own site and a master.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    fragments: [
      MishkaAutomation.Resources.Fragments.HubRuleRow,
      MishkaAutomation.Resources.Fragments.SiteFilter
    ],
    primary_read_warning?: false

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.RuleRows
  alias MishkaAutomationWeb.Hub.RuleCells

  @square "mk-b2 flex! h-[30px] w-[30px] flex-none items-center justify-center rounded-lg border border-[#ecebe6] bg-[#faf9f6] p-0 text-[#5c5a54] [&>.lbl]:sr-only"
  @square_danger "mk-b2 flex! h-[30px] w-[30px] flex-none items-center justify-center rounded-lg border border-[#f0dcd8] bg-[#fdf3f1] p-0 text-[#c0473d] [&>.lbl]:sr-only"

  mishka_gervaz do
    table do
      identity do
        name :hub_site_rules
        route "/admin/dashboard/automation/hub"
        stream_name :hub_site_rules
      end

      source do
        read_in_process true

        actions do
          read :read
          get :read
          destroy :read
        end
      end

      filters do
        filter :from, :tabs do
          options fn state ->
            [
              {__MODULE__.sites_tab(state.current_user), "site"},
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

        filter :open, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :open, value) end
        end
      end

      row_actions do
        action :edit do
          type :event
          event "hub_rule_edit"
          visible fn record, _state -> record.editable and record.from != :taken_away end

          ui do
            label fn -> dgettext("mishka_gervaz", "Edit") end
            icon "edit"
            class @square
          end
        end

        action :take_away do
          type :event
          event "hub_rule_ask_remove"
          visible fn record, _state -> record.editable and record.from != :taken_away end

          ui do
            label fn -> dgettext("mishka_gervaz", "Take away") end
            icon "trash"
            class @square_danger
          end
        end

        action :put_back do
          type :event
          event "hub_rule_restore"
          visible fn record, _state -> record.editable and record.from == :taken_away end

          ui do
            label fn -> dgettext("mishka_gervaz", "Restore") end
            icon "undo"
            class @square
          end
        end

        action :permanent_destroy do
          type :event
          event "hub_rule_ask_permanent_destroy"
          visible fn record, _state -> record.editable and record.from == :taken_away end

          ui do
            label fn -> dgettext("mishka_gervaz", "Delete permanently") end
            icon "trash"
            class @square_danger
          end
        end
      end

      data_loader do
        pagination MishkaAutomationWeb.Hub.RulePages
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50

        ui do
          show_total false
        end
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No rule of its own here yet"),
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
        template MishkaAutomationWeb.Templates.HubRuleRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "Every rule that holds on the actor's site, its own first, from memory."
      primary? true
      argument :from, :string
      argument :q, :string
      argument :open, :string
      argument :site, :string

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: 20,
                 max_page_size: 50

      prepare fn query, context ->
        rows =
          {:site, __MODULE__.place(context.actor, Ash.Query.get_argument(query, :site))}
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

  @froms ~w(own site all_sites extension taken_away)

  @doc "The tab value `value` as a `MishkaAutomation.Hub.RuleRows` `from`, nil for every rule."
  @spec from(String.t() | nil) :: RuleRows.from()
  def from(value) when value in @froms, do: String.to_existing_atom(value)
  def from(_all), do: nil

  @doc "How many rules each tab shows, for the tabs filter (`MishkaAutomation.Hub.RuleRows.counts/3`)."
  @spec counts(Ash.Query.t(), map()) :: map()
  def counts(_query, context) do
    user = context[:current_user]
    values = context[:filter_values] || %{}
    RuleRows.counts({:site, place(user, values[:site])}, user, values[:q])
  end

  @doc "Whose rules the table shows: the reader's own site, or the one a master on All sites keeps it to."
  @spec place(map() | nil, String.t() | nil) :: String.t() | nil
  def place(%{site_id: nil}, "" <> site_id) when site_id != "", do: site_id
  def place(%{site_id: site_id}, _picked), do: site_id
  def place(nil, _picked), do: nil

  @doc "The name of the tab of the sites' own rules: one site's for its reader, each site's on All sites."
  @spec sites_tab(map() | nil) :: String.t()
  def sites_tab(%{site_id: nil}), do: dgettext("mishka_gervaz", "Each site")
  def sites_tab(_reader), do: dgettext("mishka_gervaz", "This site")
end
