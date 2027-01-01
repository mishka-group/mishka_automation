# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.TrustRuleRows do
  @moduledoc """
  The rows of Autonomy levels' Never allowed (#168), the template of `MishkaAutomation.BlockRule`'s
  `:trust_rules` table, drawn on the dark box the page puts it in: one row a rule, the oldest
  first, with what it holds for and the pattern small beside, why, its site for a master on All sites, how many steps it refused this
  month and when it was added. Pressing a row sends `rule_open`, which opens its drawer with
  **Lift this rule**.

  While a read that starts the list afresh runs, the rows fade and three grey rows take their
  place after 0.2 s; the first read shows only those grey rows. More than a page ends with "Show
  more rules".

  ## Test ids

  `trust-rule-row`, `trust-rule-skeleton`, `trust-rule-empty`, and in each row
  `trust-rule-words`, `trust-rule-pattern`, `trust-rule-site`, `trust-rule-refused`, `trust-rule-added`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomation.PlainWords
  alias MishkaAutomationWeb.{Components, PageFilters}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaAutomationWeb.Trust.{Cells, When}
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @impl true
  def name, do: :trust_rule_rows

  @impl true
  def label, do: gettext("Never allowed")

  @impl true
  def icon, do: "hero-shield-exclamation"

  @impl true
  def description, do: gettext("One row a rule no workflow may break, at any level")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type != :more)

    ~H"""
    <div id={@static.id} data-testid="trust-rule-table">
      <PageFilters.site
        table={%{state: @state, static: @static, myself: @myself}}
        class={["mb-2.5", PageFilters.beside()]}
        testid="trust-rule-site-filter"
      />

      <div :if={@loading?} class="mk-late flex flex-col gap-1.5" data-testid="trust-rule-skeleton">
        <span :for={_ <- 1..3} class="h-11 rounded-[11px] bg-white/10"></span>
      </div>

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col gap-1.5", @loading? && "mk-stale"]}
        data-testid="trust-rule-rows"
      >
        <.render_item
          :for={{id, record} <- @stream}
          id={id}
          record={record}
          static={@static}
          state={@state}
        />
      </div>

      <div
        :if={@empty? and !@failed? and !@loading?}
        class="rounded-[11px] border border-dashed border-white/20 px-4 py-5 text-center text-[12.5px] font-semibold text-[#cfccc4]"
        data-testid="trust-rule-empty"
      >
        {gettext("Nothing is blocked")}
        <span class="mt-1 block text-[11.5px] font-medium text-[#a8a5a0]">
          {gettext("Add a rule for a step type or a tool no workflow may ever run.")}
        </span>
      </div>

      <div :if={@state.has_more?} class="flex justify-end pt-2.5">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show more rules")}
          class="inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-white/20 bg-white/10 px-[13px] text-xs font-bold text-white hover:bg-white/15"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    rule = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(rule))
      |> assign(:open, open(assigns.static, rule))
      |> assign(:site, MishkaAutomationWeb.Helpers.site_name(rule))
      |> assign(:at, When.text(rule.inserted_at, rule.site_id))
      |> assign(:at_title, When.title(rule.inserted_at, rule.site_id))
      |> assign(:refused, Cells.refused_text(rule.refused_since))
      |> assign(:hit?, (rule.refused_since || 0) > 0)

    ~H"""
    <div
      id={@id}
      role="row"
      data-testid="trust-rule-row"
      class={[
        "relative flex flex-wrap items-center gap-x-3 gap-y-1 rounded-[11px] border border-white/10 bg-white/5 px-3.5 py-2.5 transition-colors hover:bg-white/10",
        @new? && "mk-new"
      ]}
    >
      <button
        :if={@open}
        type="button"
        phx-click={@open}
        data-role="gervaz-row-button"
        class="absolute inset-0 z-0 cursor-pointer rounded-[inherit] border-0 bg-transparent p-0 outline-none focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-[#b9b6f5]"
      >
        <span class="sr-only">{gettext("Open the rule {$rule}",
          rule: PlainWords.rule(@record.pattern)
        )}</span>
      </button>
      <span class="pointer-events-none relative flex min-w-0 flex-[1_1_220px] flex-col">
        <span class="truncate text-[12.5px] font-bold text-white" data-testid="trust-rule-words">
          {PlainWords.rule(@record.pattern)}
        </span>
        <span :if={@record.why not in [nil, ""]} class="truncate text-[11.5px] text-[#b3b0a8]">
          {@record.why}
        </span>
        <span
          class={[Components.mono_font(), "truncate text-[10px] text-[#8f8c84]"]}
          data-testid="trust-rule-pattern"
        >
          {@record.pattern}
        </span>
      </span>
      <span
        :if={@site}
        class="pointer-events-none relative rounded-[6px] bg-white/10 px-1.5 py-0.5 text-[10.5px] font-bold text-[#dcd9d0]"
        data-testid="trust-rule-site"
      >
        {@site}
      </span>
      <span
        class={[
          "pointer-events-none relative text-[11.5px] font-semibold whitespace-nowrap",
          (@hit? && "text-[#f2a7b6]") || "text-[#a8a5a0]"
        ]}
        data-testid="trust-rule-refused"
      >
        {@refused}
      </span>
      <span
        class="pointer-events-none relative text-[11px] font-medium whitespace-nowrap text-[#8f8c84]"
        title={@at_title}
        data-testid="trust-rule-added"
      >
        {@at}
      </span>
    </div>
    """
  end

  defp open(static, record) do
    case Shared.row_event(static, record) do
      {event, values} -> JS.push(event, value: values)
      nil -> nil
    end
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-1.5" data-testid="trust-rule-skeleton">
      <span :for={_ <- 1..3} class="h-11 rounded-[11px] bg-white/10"></span>
    </div>
    """
  end
end
