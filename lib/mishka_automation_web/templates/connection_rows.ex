# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.ConnectionRows do
  @moduledoc """
  The rows of the Connections part of the Settings page (#31), the template of
  `MishkaAutomation.Connection`'s table, drawn as the design draws them: a search box and the
  All / Needs a look / Paused segments on one row, then one row per connection with its tile, name,
  kind, the workflows that use it, "sealed ••••", when it was last used and its health
  ("Refused since 12:45", "Ends in 6 days"). A row opens the connection's own page
  (`MishkaAutomationWeb.Routes.connection_path/2`, by its slug); a master on All sites sees each
  row's site, and its link names that site.

  The search and the segments are the table's own `:q` and `:look` filters, sent to the table as
  its `"filter"` event. While a read that starts the list afresh runs, the rows fade and after
  0.2 s four grey rows take their place. A list with nothing in it says how to make the first
  connection; one that a filter emptied says so and offers "Clear the filter". A first read that
  fails draws gervaz's error block with "Try again". More than one page of rows ends with
  "Load more connections".

  The Used by column is the connection's `used_by` aggregate: the workflows of its site whose steps
  name it, read with the rows in the same query.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomationWeb.{Components, PageFilters}
  alias MishkaAutomationWeb.Settings.{ConnectionCells, Frame}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaCmsCoreWeb.Templates.SiteCell
  alias MishkaGervaz.Table.Templates.Shared

  # The columns follow the width of the card, not the screen: the sidebar and the settings' own menu
  # take their share. Under 860px the Secret goes, which reads the same on every row, and under 620px
  # only the name and the health stay, so the health is never cut and the table never scrolls
  # sideways. The cards of a tablet and a phone, under 981px of screen, show every value.
  @grid "grid-cols-[minmax(0,1.5fr)_122px_100px_104px_88px_148px] " <>
          "@max-[859px]:grid-cols-[minmax(0,1fr)_114px_92px_80px_148px] " <>
          "@max-[619px]:grid-cols-[minmax(0,1fr)_148px]"
  @narrow_hidden "min-[981px]:@max-[859px]:hidden"
  @tight_hidden "min-[981px]:@max-[619px]:hidden"
  @skeleton ["62%", "48%", "70%", "54%"]
  @segments [{"all", "All"}, {"look", "Needs a look"}, {"paused", "Paused"}]

  @impl true
  def name, do: :connection_rows

  @impl true
  def label, do: gettext("Connections")

  @impl true
  def icon, do: "hero-key"

  @impl true
  def description, do: gettext("One row per connection, newest first")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:skeleton, @skeleton)
      |> assign(:q, Helpers.filter_value(state, :q))
      |> assign(:look, Helpers.filter_value(state, :look) || "all")
      |> assign(:counts, Map.get(state.filter_counts || %{}, :look) || %{})
      |> assign(:segments, @segments)
      |> assign(:filtered?, filtered?(state))

    ~H"""
    <div id={@static.id} class="@container" data-testid="connections-table">
      <form
        id={"#{@static.id}-filter"}
        phx-change="filter"
        phx-submit="filter"
        phx-target={@myself}
        role="search"
        class="flex flex-wrap items-center gap-2.5 px-5 pb-3"
      >
        <div class="relative max-w-[320px] flex-[1_1_220px]">
          <input
            type="text"
            name="q"
            value={@q || ""}
            placeholder={gettext("Search by name or kind…")}
            aria-label={gettext("Search connections")}
            phx-debounce="300"
            data-testid="connections-search"
            class="mk-field h-9 w-full rounded-[11px] border border-[#ecebe6] bg-white pr-[13px] pl-[34px] text-[12.5px] font-medium text-[#3a382f] outline-none"
          />
          <span class="pointer-events-none absolute top-2.5 left-[11px] flex text-[#6f6d68]">
            <Components.glyph name="search" size={15} />
          </span>
        </div>
        <fieldset
          class="m-0 flex gap-[3px] rounded-[10px] border border-[#ecebe6] bg-[#f6f5f2] p-[3px]"
          data-testid="connections-segments"
        >
          <legend class="sr-only">{gettext("Show")}</legend>
          <label
            :for={{value, label} <- @segments}
            data-testid={"connections-segment-#{value}"}
            class={[
              "flex h-7 cursor-pointer items-center gap-1.5 rounded-[7px] px-3 text-[11.5px] font-bold whitespace-nowrap transition-colors has-focus-visible:ring-2 has-focus-visible:ring-[#c3c1f0]",
              (value == @look && "bg-white text-[#17161a] shadow-[0_1px_2px_rgba(30,28,24,0.1)]") ||
                "text-[#6f6d68]"
            ]}
          >
            <input type="radio" name="look" value={value} checked={value == @look} class="sr-only" />
            {Gettext.dgettext(MishkaCmsCore.Gettext, "default", label)}
            <span
              :if={is_integer(@counts[value])}
              class={[
                "rounded-[20px] px-1.5 text-[10px] font-extrabold",
                segment_count(value, @look)
              ]}
            >
              {Localized.number(@counts[value])}
            </span>
          </label>
        </fieldset>
        <PageFilters.site
          table={%{state: @state, static: @static, myself: @myself}}
          class={PageFilters.beside()}
          testid="connections-site"
        />
      </form>

      <div class="overflow-x-auto">
        <div class={["max-[980px]:px-5 max-[980px]:pt-1", Components.card_mode(:frame)]}>
          <div class={[
            "grid items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
            @grid,
            Components.card_mode(:head)
          ]}>
            <span>{gettext("Name")}</span>
            <span class={tight_hidden()}>{gettext("Kind")}</span>
            <span class={tight_hidden()}>{gettext("Used by")}</span>
            <span class={narrow_hidden()}>{gettext("Secret")}</span>
            <span class={tight_hidden()}>{gettext("Last used")}</span>
            <span>{gettext("Health")}</span>
          </div>

          <div :if={@loading?} class="mk-late" data-testid="connections-skeleton">
            <.skeleton_row :for={width <- @skeleton} grid={@grid} width={width} />
          </div>

          <div :if={@failed?}>{render_error(assigns)}</div>

          <div
            id={"#{@static.id}-rows"}
            phx-update="stream"
            class={[@loading? && "mk-stale"]}
            data-testid="connections-rows"
          >
            <.render_item
              :for={{id, record} <- @stream}
              id={id}
              record={record}
              static={@static}
              state={@state}
              grid={@grid}
            />
          </div>

          <div
            :if={@empty? and !@failed? and !@loading?}
            class="flex flex-col items-center gap-1.5 px-5 py-[38px] text-center"
            data-testid="connections-empty"
          >
            <span class="flex h-11 w-11 items-center justify-center rounded-[13px] bg-[#f2f1ec] text-[#5c5a54]">
              <Components.glyph name={(@filtered? && "search") || "key"} size={20} />
            </span>
            <div class={["text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {(@filtered? && gettext("No connection matches")) ||
                gettext("No connection yet")}
            </div>
            <div class="max-w-[420px] text-xs font-medium text-[#6f6d68]">
              {empty_text(@q, @look)}
            </div>
            <button
              :if={@filtered?}
              type="button"
              phx-click="clear_filters"
              phx-target={@myself}
              data-testid="connections-clear"
              class="mk-b2 mt-1.5 inline-flex h-9 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
            >
              {gettext("Clear the filter")}
            </button>
          </div>
        </div>
      </div>

      <div :if={@state.has_more?} class="flex justify-center px-5 pt-3">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Load more connections")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>

      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    record = assigns.record
    channels = MishkaAutomation.Settings.Channels.all()
    look = ConnectionCells.look_of(record, channels)
    service = ConnectionCells.service(record, channels)

    all_sites? = SiteCell.shown?(assigns.state)

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(record))
      |> assign(:path, MishkaAutomationWeb.Routes.connection_path(record, site: all_sites?))
      |> assign(:look, look)
      |> assign(:service, service.label)
      |> assign(:site, all_sites? && SiteCell.name(record))
      |> assign(:used, record.used_by || 0)
      |> assign(:health, ConnectionCells.health_entry(record))

    ~H"""
    <div
      id={@id}
      role="row"
      data-testid="connection-row"
      data-health={@record.health}
      class={[
        "mk-row relative grid items-center gap-3 border-b border-[#f0efea] px-5 py-[11px]",
        @grid,
        Components.card_mode(:row),
        "max-[980px]:bg-white",
        @new? && "mk-new"
      ]}
    >
      <span class="flex min-w-0 items-center gap-2.5 min-[641px]:max-[980px]:col-span-full">
        <Frame.tile tone={@look.tone} icon={@look.icon} size={30} />
        <span class="flex min-w-0 flex-col">
          <.link
            navigate={@path}
            title={@record.health == :failed && @record.failed_why}
            class="truncate text-[13px] font-bold text-[#17161a] no-underline after:absolute after:inset-0 after:content-['']"
            data-testid={"connection-#{@record.id}"}
          >
            {@record.name}
          </.link>
          <Components.chip
            :if={@record.trusted_at}
            testid="connection-trusted"
            class="mt-1 self-start"
            title={gettext("What it brings counts as this site's own words.")}
          >
            <Components.glyph name="shield" size={11} /> {gettext("Trusted source")}
          </Components.chip>
          <Components.site_label
            :if={@site not in [nil, false, ""]}
            name={@site}
            testid="connection-site"
            class="max-w-full overflow-hidden"
          />
        </span>
      </span>
      <span class={[Components.card_mode(:cell), tight_hidden()]}>
        <Components.card_label>{gettext("Kind")}</Components.card_label>
        <span
          class="inline-flex items-center gap-1.5 rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-[3px] text-[11px] font-semibold whitespace-nowrap text-[#3a382f]"
          data-testid="connection-service"
        >
          {@service}
        </span>
      </span>
      <span
        class={[
          "text-xs font-semibold text-[#5c5a54]",
          Components.card_mode(:cell),
          tight_hidden()
        ]}
        data-testid="connection-used"
      >
        <Components.card_label>{gettext("Used by")}</Components.card_label>
        {gettext(
          ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
          count: @used
        )}
      </span>
      <span class={[Components.card_mode(:cell), narrow_hidden()]}>
        <Components.card_label>{gettext("Secret")}</Components.card_label>
        <span class={[
          "flex items-center gap-2 text-[11px] whitespace-nowrap text-[#5c5a54]",
          Components.mono_font()
        ]}>
          <Components.glyph name="key" size={12} />{gettext("sealed")} ••••
        </span>
      </span>
      <span
        class={[
          "text-[11px] text-[#5c5a54]",
          Components.mono_font(),
          Components.card_mode(:cell),
          tight_hidden()
        ]}
        data-testid="connection-last-used"
      >
        <Components.card_label>{gettext("Last used")}</Components.card_label>
        {ConnectionCells.last_used_text(@record.last_used_at)}
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("Health")}</Components.card_label>
        <Components.pill
          entry={@health}
          class="px-[9px]! py-[3px]!"
          testid={"connection-health-#{@record.id}"}
        />
      </span>
    </div>
    """
  end

  attr(:grid, :string, required: true)
  attr(:width, :string, required: true)

  defp skeleton_row(assigns) do
    ~H"""
    <div class={[
      "grid items-center gap-3 border-b border-[#f0efea] px-5 py-[11px]",
      @grid,
      Components.card_mode(:row),
      "max-[980px]:bg-white"
    ]}>
      <span class="mk-skel h-7 rounded-[7px]" style={"width: #{@width}"}></span>
      <span class={["mk-skel h-5 rounded-[7px]", tight_hidden()]}></span>
      <span class={["mk-skel h-3.5 rounded-[7px]", tight_hidden()]}></span>
      <span class={["mk-skel h-3.5 rounded-[7px]", narrow_hidden()]}></span>
      <span class={["mk-skel h-3.5 rounded-[7px]", tight_hidden()]}></span>
      <span class="mk-skel h-[22px] rounded-[20px]"></span>
    </div>
    """
  end

  @impl true
  def render_loading(assigns) do
    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:skeleton, @skeleton)

    ~H"""
    <div class="mk-late @container" data-testid="connections-skeleton">
      <.skeleton_row :for={width <- @skeleton} grid={@grid} width={width} />
    </div>
    """
  end

  defp narrow_hidden, do: @narrow_hidden
  defp tight_hidden, do: @tight_hidden

  defp filtered?(state),
    do:
      Enum.any?([:q, :site], &Helpers.filter_value(state, &1)) or
        Helpers.filter_value(state, :look) not in [nil, "all"]

  defp segment_count(value, value), do: "bg-[#eeedfb] text-[#4f4bcc]"
  defp segment_count(_value, _look), do: "bg-[#ebeae5] text-[#6f6d68]"

  @doc false
  def empty_text(nil, "all"),
    do:
      gettext(
        "A connection keeps a key, a token or a signing secret for this site. New connection makes the first one."
      )

  def empty_text(nil, _look), do: gettext("No connection is in this state now.")

  def empty_text(q, _look),
    do: gettext("Nothing fits \"{$search}\". Try a name, or a kind such as API key.", search: q)
end
