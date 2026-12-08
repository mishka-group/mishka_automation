# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.EventLog do
  @moduledoc """
  The look of the Control room log's filters (board "Control room"), the table of
  `MishkaAutomation.RunEvent` (`MishkaAutomation.Resources.Fragments.RunEventLog`). The page draws
  them with `MishkaGervaz.Table.Web.FilterBar` and lists the lines itself (a stream keyed by
  `seq`, paged by keyset, held while paused), so this template draws only `render_filters/1`: the
  search in the log's mono type with its glass, "Done by", and, for a master on All sites, the
  site of the event, "All N sites" first. On a phone the bar is hidden, as the design's phone log
  shows no filters. `render/1` and `render_item/1` draw nothing: the lines are the page's.

  Every control has a `data-testid`; the form keeps the id `control-filters`, so LiveView
  restores it after a reconnect.
  """

  use MishkaCmsCoreWeb.TableTemplate

  alias MishkaAutomationWeb.Components

  @field "mk-field h-9 cursor-pointer rounded-[11px] border border-[#ecebe6] bg-white px-2.5 " <>
           "text-xs font-semibold text-[#3a382f] outline-none"

  @impl true
  def name, do: :event_log

  @impl true
  def label, do: gettext("Events")

  @impl true
  def icon, do: "hero-list-bullet"

  @impl true
  def description, do: gettext("The Control room's log of events")

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@static.id}></div>
    """
  end

  @impl true
  def render_item(assigns), do: ~H""

  @impl true
  def render_filters(assigns) do
    filters = Map.new(assigns.static.filters, &{&1.name, &1})
    values = assigns.state.filter_values

    assigns =
      assign(assigns,
        q: Map.get(values, :q, ""),
        by: Map.get(values, :by, ""),
        site: Map.get(values, :site, ""),
        by_filter: filters[:by],
        site_filter: filters[:site],
        field: @field
      )

    ~H"""
    <form
      id="control-filters"
      phx-change="filter"
      phx-submit="filter"
      phx-target={@myself}
      class="flex flex-wrap items-center gap-2 px-5 pt-3.5 max-[640px]:hidden"
      data-testid="control-filters"
    >
      <div class="relative min-w-[200px] flex-[1_1_260px]">
        <input
          type="text"
          name="q"
          value={@q}
          maxlength="120"
          phx-debounce="300"
          autocomplete="off"
          placeholder={gettext("Search a message, a workflow, a run number or a trace id…")}
          aria-label={gettext("Search the events")}
          class={[
            "mk-field box-border h-9 w-full rounded-[11px] border border-[#ecebe6] bg-white pr-[13px] pl-[34px] text-[11.5px] font-medium text-[#3a382f] outline-none",
            Components.mono_font()
          ]}
          data-testid="control-search"
        />
        <span class="absolute top-[10px] left-[11px] text-[#6f6d68]">
          <Components.glyph name="search" size={15} />
        </span>
      </div>
      <select
        :if={@by_filter}
        name="by"
        aria-label={gettext("Who did it")}
        class={[@field, "min-w-[200px] max-[1100px]:min-w-0"]}
        data-testid="control-by"
      >
        <option value="" selected={@by == ""}>{gettext("Done by anyone")}</option>
        <option
          :for={{label, value} <- options(@by_filter)}
          value={value}
          selected={@by == value}
        >
          {label}
        </option>
      </select>
      <select
        :if={@site_filter}
        name="site"
        aria-label={gettext("Site of the event")}
        class={@field}
        data-testid="control-event-site"
      >
        <option value="" selected={@site == ""}>
          {gettext("All %{count} sites", count: length(options(@site_filter)))}
        </option>
        <option
          :for={{label, value} <- options(@site_filter)}
          value={value}
          selected={@site == value}
        >
          {label}
        </option>
      </select>
    </form>
    """
  end

  defp options(%{options: options}) when is_list(options),
    do: Enum.map(options, fn {label, value} -> {to_string(label), to_string(value)} end)

  defp options(_filter), do: []
end
