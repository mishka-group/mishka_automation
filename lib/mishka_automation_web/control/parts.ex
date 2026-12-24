# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Parts do
  @moduledoc """
  The parts of the Control room (`MishkaAutomationWeb.Live.Admin.Dashboard.Control.Index`), drawn
  as the design draws them:

    * `styles/1`: the map's hover cards, its moving lines and the trace's rows;
    * `vitals/1`: the six vital signs, each with its line of the last two minutes;
    * `live_map/1`: the focus chips and picks, the five columns of boxes joined by lines
      (`MishkaAutomationWeb.Control.Map`), each box with its hover card, and the legend;
    * `stages/1`: the same map below 1420px and on a phone, one folding stage for each column;
    * `log_head/1`, `log_filters/1`, `log_bars/1`, `log_line/1` and `log_foot/1`: the events and
      their controls;
    * `trace/1`: one run as a trace (`MishkaAutomationWeb.Control.Trace`), and `trace_gone/1` in
      its place for a run the reader cannot see.

  The press of every control is the LiveView's event; what opens a page is a link.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Run.LogSources
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Control.Helpers
  alias MishkaAutomationWeb.Control.Map, as: MapLayout
  alias MishkaAutomationWeb.Control.MapZoom
  alias MishkaAutomationWeb.Control.Sample
  alias MishkaAutomationWeb.Control.Trace
  alias MishkaCmsCoreWeb.Live.Admin.LivePage
  alias Phoenix.LiveView.JS

  @map_width 1092

  @grid "70px 62px 112px minmax(0,1fr) 132px 56px"

  @doc "The grid of a row of the log."
  @spec grid() :: String.t()
  def grid, do: @grid

  @doc """
  The page's own styles: the hover cards of the map, its moving lines, the trace's rows, and the
  lines of the run whose trace is open (`trace`), marked in the log without drawing its rows again.
  """
  attr(:nonce, :string, default: nil)
  attr(:trace, :string, default: nil)

  def styles(assigns) do
    ~H"""
    <style nonce={@nonce} data-testid="control-styles">
      @keyframes mk-flow{to{stroke-dashoffset:-18}}
      @keyframes mk-pop{from{opacity:0;transform:scale(.97) translateY(6px)}to{opacity:1;transform:none}}
      .cr-node .cr-tip{display:none}
      .cr-node:hover,.cr-node:focus-within{z-index:40;opacity:1!important}
      .cr-node:hover .cr-tip,.cr-node:focus-within .cr-tip{display:block;animation:mk-pop .14s}
      .cr-box{transition:border-color .15s,box-shadow .15s}
      .cr-node:hover .cr-box{border-color:#5b57d6!important;box-shadow:0 6px 18px rgba(79,75,204,.16)}
      .cr-link{fill:none;vector-effect:non-scaling-stroke;transition:stroke .2s}
      .cr-flow{animation:mk-flow .9s linear infinite}
      .cr-held .cr-flow{animation-play-state:paused}
      .cr-span{transition:background .15s}.cr-span:hover{background:#f2f1fc!important}
      @media (hover:none),(pointer:coarse){.cr-node .cr-tip{display:none!important}.cr-node .cr-sheet{display:block}}
    </style>
    <style :if={@trace} nonce={@nonce} data-testid="control-trace-style">
      {".cr-line[data-run=\"#{@trace}\"]{background:#fbfaff}.cr-line[data-run=\"#{@trace}\"] .cr-tr{background:#5b57d6;border-color:#5b57d6;color:#fff}"}
    </style>
    """
  end

  ## The vital signs

  @doc """
  The six vital signs. A tile is `%{key:, label:, value:, note:, ink:, fill:, spark:, href:,
  blink:, sample:, phone:, order:}`: `spark` the counts of its line, `sample` the words of its
  Sample chip, a small tag in the tile's top corner that leaves its three lines as the design
  draws them (nil for a real number), `phone` false for a tile the phone leaves out and `order`
  its place on a phone.
  """
  attr(:tiles, :list, required: true)

  def vitals(assigns) do
    ~H"""
    <section
      class="grid grid-cols-6 overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)] max-[1420px]:grid-cols-3 max-[640px]:grid-cols-2 max-[640px]:gap-2 max-[640px]:overflow-visible max-[640px]:border-0 max-[640px]:bg-transparent max-[640px]:shadow-none"
      data-testid="control-vitals"
    >
      <.link
        :for={{tile, index} <- Enum.with_index(@tiles)}
        navigate={tile.href}
        class={[
          "mk-row relative block min-w-0 px-4 pt-3.5 pb-3 text-inherit no-underline max-[640px]:rounded-[14px] max-[640px]:border max-[640px]:border-[#ecebe6] max-[640px]:bg-white max-[640px]:px-[13px] max-[640px]:py-2.5",
          index > 0 && "border-l border-[#f0efea]",
          index == 3 && "max-[1420px]:border-transparent",
          tile.phone == false && "max-[640px]:hidden",
          phone_order(tile.order)
        ]}
        data-testid={"control-vital-#{tile.key}"}
      >
        <Components.sample_chip
          :if={tile.sample}
          title={tile.sample}
          class="absolute top-px right-1.5 !px-[5px] !py-0 !text-[8.5px] !leading-[10px] max-[640px]:-top-1.5"
          testid="control-vital-sample"
        />
        <div class="flex min-w-0 items-center gap-1.5 text-[10px] font-bold uppercase tracking-[0.1em] text-[#5c5a54] max-[640px]:text-[9.5px] max-[640px]:leading-[13px] max-[640px]:tracking-[0.08em]">
          <span
            class={["h-1.5 w-1.5 flex-none rounded-full", tile.blink && "mk-blink"]}
            style={"background: #{tile.ink}"}
          ></span>
          <span class={["truncate", tile[:short] && "max-[640px]:hidden"]}>{tile.label}</span>
          <span :if={tile[:short]} class="hidden truncate max-[640px]:inline">{tile.short}</span>
        </div>
        <div class="mt-[7px] flex items-end justify-between gap-2 max-[640px]:mt-[5px] max-[640px]:gap-1.5">
          <div class={[
            "h-[26px] flex-none overflow-hidden text-[26px] leading-none font-semibold tracking-[-0.02em] text-[#17161a] max-[640px]:h-[22px] max-[640px]:text-[22px]",
            Components.space_font()
          ]}>
            <span class="mk-tick" id={"control-vital-#{tile.key}-#{tile.value}"} data-role="value">
              {tile.value}
            </span>
          </div>
          <.spark counts={tile.spark} ink={tile.ink} fill={tile.fill} />
        </div>
        <div class="mt-[7px] flex min-w-0 items-start gap-1.5 text-[11px] leading-[1.45] font-medium text-[#6f6d68] max-[640px]:mt-[5px] max-[640px]:h-[14px] max-[640px]:items-center max-[640px]:text-[10.5px] max-[640px]:leading-[14px] max-[640px]:font-semibold">
          <span
            class={[
              "line-clamp-2 min-w-0 max-[640px]:truncate",
              tile[:phone_note] && "max-[640px]:hidden"
            ]}
            data-role="note"
          >
            {tile.note}
          </span>
          <span :if={tile[:phone_note]} class="hidden min-w-0 truncate max-[640px]:inline">
            {tile.phone_note}
          </span>
        </div>
      </.link>
    </section>
    """
  end

  defp phone_order(1), do: "max-[640px]:order-1"
  defp phone_order(2), do: "max-[640px]:order-2"
  defp phone_order(3), do: "max-[640px]:order-3"
  defp phone_order(4), do: "max-[640px]:order-4"
  defp phone_order(_last), do: "max-[640px]:order-5"

  attr(:counts, :list, required: true)
  attr(:ink, :string, required: true)
  attr(:fill, :string, required: true)

  defp spark(assigns) do
    top = Enum.max([1 | assigns.counts])
    last = length(assigns.counts) - 1
    flat? = flat?(assigns.counts)

    points =
      assigns.counts
      |> Enum.with_index()
      |> Enum.map(fn {count, index} ->
        {index * 74 / max(last, 1), if(flat?, do: 14, else: 24 - count / top * 20)}
      end)

    line =
      Enum.map_join(points, " ", fn {x, y} ->
        "#{Helpers.one_decimal(x)},#{Helpers.one_decimal(y)}"
      end)

    {_x, end_y} = List.last(points) || {74, 24}
    area = if flat?, do: nil, else: line <> " 74,26 0,26"

    assigns = assign(assigns, line: line, area: area, end_y: Helpers.one_decimal(end_y))

    ~H"""
    <svg
      width="74"
      height="26"
      viewBox="0 0 74 26"
      aria-hidden="true"
      class="min-w-10 shrink overflow-visible max-[640px]:h-[22px] max-[640px]:w-[62px]"
      preserveAspectRatio="none"
      data-role="spark"
    >
      <polyline :if={@area} points={@area} style={"fill: #{@fill}; stroke: none"} />
      <polyline
        points={@line}
        style={"fill: none; stroke: #{@ink}; stroke-width: 1.6; stroke-linejoin: round; stroke-linecap: round"}
      />
      <circle cx="74" cy={@end_y} r="2.4" style={"fill: #{@ink}"} />
    </svg>
    """
  end

  # A line that never moves above nought is drawn flat through the middle, with no area under
  # it, so a steady count does not read as a full block.
  defp flat?([first | rest]) when first > 0, do: Enum.all?(rest, &(&1 == first))
  defp flat?(_counts), do: false

  ## The live map

  @doc """
  The live map: the focus chips and the picks, the column heads, the boxes and their lines
  (`map`, `MishkaAutomationWeb.Control.Map.layout/2`), and the legend. `focus` is the focus the
  address names, `events` the box whose events the log shows, `picks` the selects (`%{name:,
  label:, value:, options:, hot:}`), `site_pick` a master's site pick before them
  (`%{current_user:, chosen:}`, drawn by `MishkaAutomationWeb.Control.SitePick`; `nil` for a site
  admin), `held` the page's `@live_held`.

  Below 1420px the map keeps its desktop shape: the column heads and the canvas are drawn
  `map_width/0` wide inside a box that scrolls by touch, drags with a mouse and zooms (the core's
  `PanZoom` hook, which measures the fit and reads a pinch, since `Phoenix.LiveView.JS` cannot), at
  `zoom` (`MishkaAutomationWeb.Control.MapZoom`), with "-", "+" and "Fit" over it. On a touch
  screen (no hover, or a coarse pointer) a box opens its sheet (`box_sheet/1`) where a mouse shows its tip.
  """
  attr(:map, :map, required: true)
  attr(:cols, :list, required: true)
  attr(:counts, :map, required: true)
  attr(:focus, :any, default: nil)
  attr(:focus_label, :string, default: nil)
  attr(:events, :string, default: nil)
  attr(:picks, :list, default: [])
  attr(:site_pick, :map, default: nil)
  attr(:links, :integer, required: true)
  attr(:held, :any, default: nil)
  attr(:zoom, :any, default: "fit")
  attr(:fit, :float, default: nil)

  def live_map(assigns) do
    lit = Enum.count(assigns.map.nodes, & &1.lit?)
    work_empty? = not Enum.any?(assigns.map.nodes, &(&1.col == 1))

    assigns =
      assign(assigns,
        lit: lit,
        work_empty?: work_empty?,
        width: map_width(),
        zoom_css: zoom_css(assigns.zoom),
        top?: assigns.zoom != "fit" and assigns.zoom >= MapZoom.max()
      )

    ~H"""
    <section
      class={[
        "min-w-0 rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)] max-[640px]:p-3.5",
        @held && "cr-held"
      ]}
      data-testid="control-map"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <div class="flex items-center gap-[11px]">
          <span class="flex h-[34px] w-[34px] flex-none items-center justify-center rounded-[10px] bg-[#f2f1fc] text-[#5b57d6]">
            <Components.glyph name="flow" size={17} />
          </span>
          <div>
            <h2 class={[
              "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]",
              Components.space_font()
            ]}>
              {gettext("The live map")}
            </h2>
            <div class="text-xs font-medium text-[#6f6d68]">
              {gettext(
                "Work enters on the left and ends on the right. Hover a box for its numbers, press it to open its page."
              )}
            </div>
          </div>
        </div>
        <.live_pill held={@held} testid="control-map-live" />
      </div>

      <div class="mt-3.5 flex flex-wrap items-center gap-2">
        <span class="text-[10px] font-bold uppercase tracking-[0.1em] text-[#5c5a54] max-[1420px]:hidden">
          {gettext("Focus")}
        </span>
        <span class="contents max-[1420px]:hidden">
          <.focus_chip
            :for={chip <- focus_chips(@counts, @focus)}
            chip={chip}
          />
        </span>
        <span class="flex-[1_1_12px]"></span>
        <.live_component
          :if={@site_pick}
          module={MishkaAutomationWeb.Control.SitePick}
          id="control-pick-site"
          current_user={@site_pick.current_user}
          chosen={@site_pick.chosen}
        />
        <form
          :for={pick <- @picks}
          id={"control-pick-#{pick.name}"}
          phx-change="pick"
          class="contents"
          data-testid={"control-pick-#{pick.name}"}
        >
          <select
            name={pick.name}
            aria-label={pick.label}
            class={[
              "mk-field h-[30px] max-w-[190px] cursor-pointer rounded-[9px] border px-2 text-[11.5px] font-bold text-[#3a382f] outline-none",
              pick_width(pick.name),
              (pick.hot && "border-[#c3c1f0] bg-[#f2f1fc]") || "border-[#ecebe6] bg-white"
            ]}
          >
            <option
              :for={{value, label} <- pick.options}
              value={value}
              selected={value == pick.value}
            >
              {label}
            </option>
          </select>
        </form>
      </div>

      <div
        class="mt-3 hidden flex-wrap items-center gap-1.5 max-[1420px]:flex"
        data-testid="control-map-zoom"
        data-zoom={@zoom}
      >
        <span
          class="min-w-0 flex-auto text-[11px] font-semibold text-[#6f6d68] max-[640px]:basis-full"
          data-testid="control-map-zoom-hint"
        >
          {if @zoom == "fit",
            do: gettext("Pinch or press + to zoom in"),
            else: gettext("Drag to move, pinch to zoom")}
        </span>
        <button
          type="button"
          phx-click="map_zoom"
          phx-value-to="out"
          disabled={@zoom == "fit"}
          aria-label={gettext("Zoom out")}
          class={[zoom_button(), "max-[640px]:ms-auto"]}
          data-testid="control-map-zoom-out"
        >
          <Components.glyph name="minus" size={16} stroke="2.2" />
        </button>
        <span
          class="min-w-11 text-center text-xs font-bold text-[#3a382f]"
          aria-live="polite"
          data-testid="control-map-zoom-level"
        >
          {MapZoom.label(@zoom, @fit)}
        </span>
        <button
          type="button"
          phx-click="map_zoom"
          phx-value-to="in"
          disabled={@top?}
          aria-label={gettext("Zoom in")}
          class={zoom_button()}
          data-testid="control-map-zoom-in"
        >
          <Components.glyph name="plus" size={16} stroke="2.2" />
        </button>
        <button
          type="button"
          phx-click="map_zoom"
          phx-value-to="fit"
          disabled={@zoom == "fit"}
          class={[zoom_button(), "w-auto! px-3 text-xs font-bold"]}
          data-testid="control-map-zoom-fit"
        >
          {gettext("Fit")}
        </button>
      </div>

      <div
        id="control-map-view"
        phx-hook="PanZoom"
        phx-mounted={JS.ignore_attributes(["style", "data-pinching"])}
        data-zoom-width={@width}
        data-zoom-fit={to_string(@zoom == "fit")}
        data-zoom-event="map_zoom"
        data-zoom-max={MapZoom.max()}
        class="mt-4 max-[1420px]:mt-2 max-[1420px]:max-h-[min(70vh,760px)] max-[1420px]:touch-pan-x max-[1420px]:touch-pan-y max-[1420px]:cursor-grab max-[1420px]:overflow-auto max-[1420px]:overscroll-contain max-[1420px]:rounded-xl max-[1420px]:border max-[1420px]:border-[#f0efea] max-[1420px]:bg-[#fcfcfa] max-[1420px]:select-none"
        data-testid="control-map-view"
      >
        <div
          class="max-[1420px]:w-(--pz-width) max-[1420px]:p-3 max-[1420px]:[zoom:var(--pz-zoom)] max-[1420px]:[[data-pinching]_&]:[zoom:var(--pz-pinch)]"
          style={"--pz-width: #{@width}px; --pz-zoom: #{@zoom_css}"}
          data-testid="control-map-drawing"
        >
          <div class="grid" style={"grid-template-columns: #{@map.grid}"}>
            <div
              :for={{col, index} <- Enum.with_index(@cols)}
              class="pb-2"
              style={"grid-column: #{index * 2 + 1}; border-bottom: 2px solid #{col.line}"}
            >
              <div class={["text-[13px] font-semibold text-[#17161a]", Components.space_font()]}>
                {col.name}
              </div>
              <div class="truncate text-[10.5px] font-semibold text-[#6f6d68]">{col.sub}</div>
            </div>
          </div>

          <div class="relative mt-3" style={"height: #{@map.height}px"} data-testid="control-canvas">
            <svg
              viewBox={"0 0 1000 #{@map.height}"}
              preserveAspectRatio="none"
              aria-hidden="true"
              class="absolute top-0 left-0 h-full w-full overflow-visible"
            >
              <path class="cr-link" d={line(@map.paths.dim)} style="stroke: #f0efea; stroke-width: 1" />
              <path
                class="cr-link"
                d={line(@map.paths.idle)}
                style="stroke: #e0ddd6; stroke-width: 1"
              />
              <path
                class="cr-link"
                d={line(@map.paths.warn)}
                style="stroke: #e0a23a; stroke-width: 1.3; stroke-dasharray: 3 4"
              />
              <path
                class="cr-link"
                d={line(@map.paths.wait)}
                style="stroke: #e0a23a; stroke-width: 1.7"
              />
              <path
                class="cr-link"
                d={line(@map.paths.fail)}
                style="stroke: #c8546d; stroke-width: 1.7"
              />
              <path
                class="cr-link cr-flow"
                d={line(@map.paths.run)}
                style="stroke: #6d69e6; stroke-width: 1.7; stroke-dasharray: 6 12"
                data-testid="control-run-lines"
              />
            </svg>
            <div
              :for={cap <- @map.caps}
              class="absolute flex items-center gap-1.5 text-[9.5px] font-bold uppercase tracking-[0.1em] text-[#8a877f]"
              style={"left: #{cap.x}%; top: #{cap.y}px; line-height: 14px"}
            >
              {cap.text}
              <Components.sample_chip
                :if={cap.sample?}
                title={Sample.why(:bots)}
                class="!py-0 !text-[9px] !leading-[12px]"
                testid="control-group-sample"
              />
            </div>
            <.map_box :for={node <- @map.nodes} node={node} focus={@focus} events={@events} />
            <.work_empty :if={@work_empty?} place={MapLayout.column(1)} />
          </div>
        </div>
      </div>

      <div class="mt-3.5 flex flex-wrap items-center justify-between gap-2.5 border-t border-[#f0efea] pt-3">
        <div class="flex flex-wrap items-center gap-3.5 text-[11px] font-medium text-[#6f6d68]">
          <span class="inline-flex items-center gap-1.5">
            <span class="h-0 w-[18px] border-t-2 border-dashed border-[#6d69e6]"></span>
            {gettext("Work is moving")}
          </span>
          <span class="inline-flex items-center gap-1.5">
            <span class="h-0 w-[18px] border-t-2 border-[#e0a23a]"></span>
            {gettext("Waits for a person")}
          </span>
          <span class="inline-flex items-center gap-1.5">
            <span class="h-0 w-[18px] border-t-2 border-[#c8546d]"></span>
            {gettext("Failing")}
          </span>
          <span class="inline-flex items-center gap-1.5">
            <span class="h-0 w-[18px] border-t-2 border-dotted border-[#e0a23a]"></span>
            {gettext("Slow")}
          </span>
          <span class="inline-flex items-center gap-1.5">
            <span class="h-0 w-[18px] border-t border-[#c9c6bd]"></span>
            {gettext("Connected, quiet now")}
          </span>
        </div>
        <div class="flex items-center gap-2.5">
          <span class="text-[11.5px] font-semibold text-[#3a382f]" data-testid="control-lit">
            <%= if @focus do %>
              {gettext("Focus on {$name}: {$lit} of {$count} boxes are lit",
                name: @focus_label,
                lit: @lit,
                count: length(@map.nodes)
              )}
            <% else %>
              {gettext("{$boxes} boxes, {$lines} lines", boxes: length(@map.nodes), lines: @links)}
            <% end %>
          </span>
          <Components.action_button
            :if={@focus}
            phx-click="focus"
            phx-value-focus=""
            class="!h-7 !px-2.5 !text-[11px]"
            data-testid="control-clear-focus"
          >
            {gettext("Clear the focus")}
          </Components.action_button>
        </div>
      </div>
    </section>
    """
  end

  attr(:place, :any, required: true)

  defp work_empty(assigns) do
    {left, width} = assigns.place
    assigns = assign(assigns, left: left, width: width)

    ~H"""
    <div
      class="absolute top-0 rounded-[11px] border border-dashed border-[#e2e0d9] bg-[#faf9f6] px-3 py-3"
      style={"left: #{@left}%; width: #{@width}%"}
      data-testid="control-work-empty"
    >
      <.work_empty_words />
    </div>
    """
  end

  defp work_empty_words(assigns) do
    ~H"""
    <div class="text-xs font-bold text-[#17161a]">{gettext("No workflow here yet")}</div>
    <div class="mt-1 text-[11px] leading-snug font-medium text-[#6f6d68]">
      {gettext("The work shows each project and its workflows. This site has none yet.")}
    </div>
    <.link
      navigate={MishkaAutomationWeb.Routes.templates_path()}
      class="mt-2 inline-flex min-h-[30px] items-center text-[11.5px] font-bold text-[#4f4bcc] no-underline max-[1420px]:min-h-10"
    >
      {gettext("Start one from a template")}
    </.link>
    """
  end

  @doc """
  The width in px the map is drawn at inside its box below 1420px: its column heads and canvas are
  1068px wide on a 1440px screen, and the box adds 12px of padding on each side, so the map keeps
  that shape.
  """
  @spec map_width() :: pos_integer()
  def map_width, do: @map_width

  defp zoom_css("fit"), do: "var(--pz-fit, 1)"
  defp zoom_css(zoom) when is_float(zoom), do: to_string(zoom)

  defp zoom_button,
    do:
      "inline-flex h-10 w-10 flex-none cursor-pointer items-center justify-center rounded-[10px] border border-[#ecebe6] bg-white text-[#3a382f] disabled:cursor-default disabled:opacity-40"

  defp line(""), do: "M0 0"
  defp line(path), do: path

  @doc "The Live pill: Live while the page follows its site, Paused while it is held."
  attr(:held, :any, default: nil)
  attr(:testid, :string, default: "control-live")

  def live_pill(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[11px] py-1 text-[10.5px] font-bold",
        (@held && "bg-[#fdf3dc] text-[#8a5a00]") || "bg-[#edf7f1] text-[#177a53]"
      ]}
      data-testid={@testid}
      data-held={to_string(@held != nil)}
    >
      <span class={[
        "h-1.5 w-1.5 rounded-full",
        (@held && "bg-[#e0a23a]") || "mk-pulse-g bg-[#1f9d6b]"
      ]}></span>
      {if @held, do: gettext("Paused"), else: gettext("Live")}
    </span>
    """
  end

  defp focus_chips(counts, focus) do
    [
      {"", gettext("Everything"), counts.all, "#17161a", is_nil(focus),
       gettext(
         ".input {$count :number}\n.match $count\none {{1 box on the map}}\n* {{{$count} boxes on the map}}",
         count: counts.all
       )},
      {"wait", gettext("Needs you"), counts.wait, "#e0a23a", focus == {:state, :wait},
       gettext(
         ".input {$count :number}\n.match $count\none {{1 workflow needs you}}\n* {{{$count} workflows need you}}",
         count: counts.wait
       )},
      {"fail", gettext("Failing"), counts.fail, "#c8546d", focus == {:state, :fail},
       gettext(
         ".input {$count :number}\n.match $count\none {{1 workflow failing}}\n* {{{$count} workflows failing}}",
         count: counts.fail
       )},
      {"run", gettext("Running"), counts.run, "#6d69e6", focus == {:state, :run},
       gettext(
         ".input {$count :number}\n.match $count\none {{1 workflow running}}\n* {{{$count} workflows running}}",
         count: counts.run
       )}
    ]
  end

  attr(:chip, :any, required: true)

  defp focus_chip(assigns) do
    {value, label, count, dot, on?, unit} = assigns.chip

    assigns =
      assign(assigns, value: value, label: label, count: count, dot: dot, on?: on?, unit: unit)

    ~H"""
    <button
      type="button"
      phx-click="focus"
      phx-value-focus={@value}
      aria-pressed={to_string(@on?)}
      title={@unit}
      aria-label={@unit}
      data-testid={"control-focus-#{if @value == "", do: "all", else: @value}"}
      class={[
        "inline-flex h-[30px] cursor-pointer items-center gap-[7px] rounded-[9px] border px-[11px] text-[11.5px] font-bold transition-[background] duration-150 max-[640px]:h-10 max-[640px]:flex-none max-[640px]:rounded-[20px] max-[640px]:px-3 max-[640px]:text-xs",
        (@on? && "border-[#17161a] bg-[#17161a] text-white") ||
          "border-[#ecebe6] bg-white text-[#3a382f]"
      ]}
    >
      <span
        class="h-2 w-2 rounded-[2px] max-[640px]:h-[7px] max-[640px]:w-[7px]"
        style={"background: #{@dot}"}
      ></span>
      {@label}
      <span class="text-[10.5px] font-medium opacity-75" data-role="count">{@count}</span>
    </button>
    """
  end

  @doc """
  The focus chips alone, as the phone draws them over its stages. A box in focus (`focus` a
  `{:node, id}`, `label` its name, `lit` the boxes it lights) adds its own lit chip, as the
  design's phone does; while any focus is on, a line under the chips names it, with "Clear the
  focus".
  """
  attr(:counts, :map, required: true)
  attr(:focus, :any, default: nil)
  attr(:label, :string, default: nil)
  attr(:lit, :integer, default: 0)

  def phone_focus(assigns) do
    ~H"""
    <div class="hidden flex-col gap-2 max-[1420px]:flex" data-testid="control-phone-focus">
      <div class="flex gap-[7px] overflow-x-auto pb-0.5 [scrollbar-width:none]">
        <.focus_chip :for={chip <- focus_chips(@counts, @focus, @label, @lit)} chip={chip} />
      </div>
      <div
        :if={@focus}
        class="flex min-h-10 items-center justify-between gap-2.5 rounded-xl border border-[#dcdaf7] bg-[#faf9ff] ps-3 pe-1"
        data-testid="control-phone-focus-on"
      >
        <span class="min-w-0 truncate text-xs font-semibold text-[#3a382f]">
          {gettext("Focus on {$name}: {$lit} boxes lit", name: @label, lit: @lit)}
        </span>
        <button
          type="button"
          phx-click="focus"
          phx-value-focus=""
          class="inline-flex h-10 flex-none cursor-pointer items-center whitespace-nowrap rounded-[9px] border-0 bg-transparent px-2.5 text-xs font-bold text-[#4f4bcc]"
          data-testid="control-phone-clear-focus"
        >
          {gettext("Clear the focus")}
        </button>
      </div>
    </div>
    """
  end

  defp focus_chips(counts, {:node, id} = focus, label, lit) when is_binary(label) do
    focus_chips(counts, focus) ++
      [
        {"node:" <> id, label, lit, "#5b57d6", true,
         gettext(
           ".input {$count :number}\n.match $count\none {{1 box lit}}\n* {{{$count} boxes lit}}",
           count: lit
         )}
      ]
  end

  defp focus_chips(counts, focus, _label, _lit), do: focus_chips(counts, focus)

  attr(:node, :map, required: true)
  attr(:focus, :any, default: nil)
  attr(:events, :string, default: nil)

  defp map_box(assigns) do
    node = assigns.node
    tone = tone(node.state)
    mine? = assigns.focus == {:node, node.id}
    events? = MapLayout.events(node.id) != %{}
    events_on? = assigns.events == node.id

    assigns =
      assign(assigns,
        tone: tone,
        mine?: mine?,
        events?: events?,
        events_on?: events_on?,
        below?: node.y <= MapLayout.height() * 0.52,
        right?: node.col >= 3,
        chip?: node.sample? and node.col == 4,
        moving?: node.live and node.state in [:run, :wait]
      )

    ~H"""
    <div
      class="cr-node absolute"
      style={"left: #{@node.x}%; top: #{@node.y}px; width: #{@node.w}%; opacity: #{if @node.lit?, do: 1, else: 0.22}; transition: opacity .25s"}
      data-testid="control-node"
      data-id={@node.id}
      data-state={@node.state}
      data-lit={to_string(@node.lit?)}
    >
      <.box_link
        href={@node.href}
        label={"#{@node.kind}: #{@node.name}"}
        class={[
          "cr-box flex items-center gap-2 overflow-hidden border px-2.5 text-inherit no-underline",
          (@node.col == 1 && "rounded-[9px]") || "rounded-[11px]"
        ]}
        style={"height: #{@node.box}px; border-color: #{if @mine?, do: "#5b57d6", else: @tone.bd}; background: #{if @node.head, do: "#f6f5f2", else: @tone.bg}"}
      >
        <%= if @node.col == 4 do %>
          <span class="flex min-w-0 flex-auto flex-col justify-center gap-[3px]">
            <span class="flex items-center gap-[7px]">
              <span
                class={["h-2 w-2 flex-none rounded-full", @moving? && pulse(@node.state)]}
                style={"background: #{@tone.dot}"}
              ></span>
              <span class="min-w-0 truncate text-xs font-bold text-[#17161a]">{@node.name}</span>
              <Components.sample_chip
                :if={@chip?}
                title={sample_title(@node)}
                class="ml-auto !py-0 !text-[9px]"
                testid="control-node-sample"
              />
            </span>
            <span class="flex items-baseline gap-1.5">
              <span class={[
                "text-[21px] leading-none font-semibold tracking-[-0.02em] text-[#17161a]",
                Components.space_font()
              ]}>
                {@node.n}
              </span>
              <span class="truncate text-[10px] font-semibold text-[#6f6d68]">{@node.sub}</span>
            </span>
            <span :if={@node.bar} class="block h-1 rounded-sm bg-[#f0efea]">
              <span
                class="block h-1 rounded-sm"
                style={"width: #{elem(@node.bar, 0)}%; background: #{bar_bg(@node.bar)}"}
              ></span>
            </span>
          </span>
        <% else %>
          <span class="flex min-w-0 flex-auto items-center gap-2">
            <span
              class={["h-2 w-2 flex-none", @moving? && pulse(@node.state)]}
              style={"background: #{@tone.dot}; border-radius: #{if @node.head, do: "2px", else: "50%"}"}
            ></span>
            <span class="min-w-0 flex-auto">
              <span
                class="block truncate"
                style={"font-size: #{if @node.col == 1 and not @node.head, do: "11.5px", else: "12px"}; font-weight: #{if @node.head, do: 800, else: 700}; color: #{if @node.state in [:off, :draft, :pause], do: "#6f6d68", else: "#17161a"}"}
              >
                {@node.name}
              </span>
              <span
                :if={@node.sub && @node.col != 1 && !@node.slim}
                class="block truncate text-[10px] font-semibold text-[#6f6d68]"
              >
                {@node.sub}
              </span>
            </span>
            <span
              class="flex-none text-[10.5px] font-semibold"
              style={"color: #{if @node.head, do: "#17161a", else: "#5c5a54"}"}
            >
              {@node.n}
            </span>
          </span>
        <% end %>
      </.box_link>
      <button
        type="button"
        phx-click="sheet"
        phx-value-box={@node.id}
        aria-label={"#{@node.kind}: #{@node.name}"}
        aria-haspopup="dialog"
        class="cr-sheet absolute top-0 left-0 hidden w-full cursor-pointer border-0 bg-transparent p-0"
        style={"height: #{@node.box}px"}
        data-testid="control-node-sheet"
      ></button>
      <div
        :if={@node.minis}
        class="mt-1 flex h-4 items-center gap-1 pl-2.5"
        data-testid="control-node-bots"
      >
        <span
          :for={bot <- @node.minis}
          class="block h-[13px] w-[13px] rounded-[4px] border-2 border-white"
          style={"background: #{mini(bot)}"}
          title={mini_title(bot)}
        ></span>
        <span class="ml-[3px] text-[9.5px] font-semibold text-[#8a877f]">{gettext("its bots")}</span>
      </div>
      <div
        class="cr-tip absolute z-50 w-[268px] py-1.5"
        style={tip_place(@below?, @right?)}
        data-testid="control-tip"
      >
        <div class="rounded-[14px] border border-[#e2e0d9] bg-white px-3.5 py-[13px] shadow-[0_16px_38px_rgba(23,22,26,0.18)]">
          <div class="flex items-center justify-between gap-2">
            <span class="text-[9.5px] font-bold uppercase tracking-[0.1em] text-[#4f4bcc]">
              {@node.kind}
            </span>
            <span class="flex items-center gap-1.5">
              <Components.sample_chip :if={@node.sample?} title={sample_title(@node)} />
              <span
                class="inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[9px] py-0.5 text-[10px] font-bold"
                style={"background: #{@tone.st_bg}; color: #{@tone.st_fg}"}
              >
                <span class="h-[5px] w-[5px] rounded-full" style={"background: #{@tone.dot}"}></span>
                {state_text(@node)}
              </span>
            </span>
          </div>
          <div class={[
            "mt-[5px] text-[15px] leading-tight font-semibold text-[#17161a]",
            Components.space_font()
          ]}>
            {@node.name}
          </div>
          <div :if={@node.note} class="mt-0.5 text-[11.5px] leading-snug font-medium text-[#5c5a54]">
            {@node.note}
          </div>
          <div class="mt-[9px] flex flex-col">
            <div
              :for={{key, value} <- @node.rows}
              class="flex items-baseline justify-between gap-2.5 border-t border-[#f4f3ef] py-1"
            >
              <span class="text-[11px] font-semibold text-[#6f6d68]">{key}</span>
              <span class={[
                "text-right text-[11px] font-semibold text-[#17161a]",
                Components.mono_font()
              ]}>
                {value}
              </span>
            </div>
          </div>
          <div :if={@node.bar} class="mt-1.5 h-[5px] rounded-[3px] bg-[#f0efea]">
            <div
              class="h-[5px] rounded-[3px]"
              style={"width: #{elem(@node.bar, 0)}%; background: #{bar_bg(@node.bar)}"}
            >
            </div>
          </div>
          <div class="mt-2.5 flex gap-1.5">
            <Components.action_button
              icon="target"
              icon_size={12}
              phx-click="focus"
              phx-value-focus={if @mine?, do: "", else: "node:" <> @node.id}
              aria-label={
                if @mine?,
                  do: gettext("Clear the focus on {$name}", name: @node.name),
                  else: gettext("Focus the map on {$name}", name: @node.name)
              }
              class={[
                "!h-[30px] flex-1 !px-2 !text-[11px]",
                @mine? && "!border-[#c3c1f0] !bg-[#f2f1fc] !text-[#4f4bcc]"
              ]}
              data-testid="control-tip-focus"
            >
              {if @mine?, do: gettext("Clear the focus"), else: gettext("Focus on it")}
            </Components.action_button>
            <Components.action_button
              :if={@events?}
              icon="list"
              icon_size={12}
              phx-click="events"
              phx-value-box={if @events_on?, do: "", else: @node.id}
              aria-label={
                if @events_on?,
                  do: gettext("Show all events again, not only {$name}", name: @node.name),
                  else: gettext("Show only the events of {$name}", name: @node.name)
              }
              class="!h-[30px] flex-1 !px-2 !text-[11px]"
              data-testid="control-tip-events"
            >
              {if @events_on?, do: gettext("All events"), else: gettext("Its events")}
            </Components.action_button>
          </div>
          <div :if={@node.href} class="mt-2 text-[10.5px] font-semibold text-[#8a877f]">
            {gettext("Press the box to open {$page}.", page: @node.opens)}
          </div>
        </div>
      </div>
    </div>
    """
  end

  attr(:href, :string, default: nil)
  attr(:label, :string, required: true)
  attr(:class, :any, default: nil)
  attr(:style, :string, default: nil)
  slot(:inner_block, required: true)

  defp box_link(%{href: href} = assigns) when is_binary(href) do
    ~H"""
    <.link navigate={@href} aria-label={@label} class={@class} style={@style} data-role="box">
      {render_slot(@inner_block)}
    </.link>
    """
  end

  defp box_link(assigns) do
    ~H"""
    <span tabindex="0" aria-label={@label} class={@class} style={@style} data-role="box">
      {render_slot(@inner_block)}
    </span>
    """
  end

  defp tip_place(true, false), do: "top: 100%; left: 0"
  defp tip_place(true, true), do: "top: 100%; right: 0"
  defp tip_place(false, false), do: "bottom: 100%; left: 0"
  defp tip_place(false, true), do: "bottom: 100%; right: 0"

  defp pick_width("team"), do: "min-w-[131px]"
  defp pick_width(_project), do: "min-w-[101px]"

  defp pulse(:wait), do: "mk-pulse-a"
  defp pulse(_run), do: "mk-pulse-i"

  defp bar_bg({_pct, :wait}), do: "#e0a23a"
  defp bar_bg(_bar), do: "#5b57d6"

  defp mini(:awake), do: "#1f9d6b"
  defp mini(:held), do: "#e0a23a"
  defp mini(_asleep), do: "#a8a5a0"

  defp mini_title(:awake), do: gettext("A bot: awake")
  defp mini_title(:held), do: gettext("A bot: held")
  defp mini_title(_asleep), do: gettext("A bot: asleep")

  defp sample_title(%{col: 4}), do: Sample.why(:guards)
  defp sample_title(_team_or_machine), do: Sample.why(:bots)

  defp state_text(%{held?: true}), do: gettext("Held")
  defp state_text(node), do: tone(node.state).label

  @doc "The look of a box's state: its dot, border and background, and its state pill."
  @spec tone(atom()) :: map()
  def tone(:run),
    do: look("#6d69e6", "#dcdaf7", "#faf9ff", gettext("Running"), "#f2f1fc", "#4f4bcc")

  def tone(:wait),
    do: look("#e0a23a", "#f0e1b8", "#fffdf6", gettext("Waits for a person"), "#fdf3dc", "#8a5a00")

  def tone(:fail),
    do: look("#c8546d", "#f0d5dc", "#fdf4f6", gettext("Failing"), "#fbeef1", "#a23a52")

  def tone(:warn),
    do: look("#e0a23a", "#ecebe6", "#ffffff", gettext("Needs a look"), "#fdf3dc", "#8a5a00")

  def tone(:idle),
    do: look("#a8a5a0", "#ecebe6", "#ffffff", gettext("Idle"), "#f2f1ec", "#5c5a54")

  def tone(:off), do: look("#d6d3cb", "#ecebe6", "#faf9f6", gettext("Off"), "#f2f1ec", "#5c5a54")

  def tone(:pause),
    do: look("#a8a5a0", "#ecebe6", "#faf9f6", gettext("Paused"), "#f2f1ec", "#5c5a54")

  def tone(:draft),
    do: look("#d6d3cb", "#ecebe6", "#faf9f6", gettext("Draft"), "#f2f1ec", "#5c5a54")

  def tone(_ok),
    do: look("#1f9d6b", "#ecebe6", "#ffffff", gettext("Healthy"), "#edf7f1", "#177a53")

  defp look(dot, bd, bg, label, st_bg, st_fg),
    do: %{dot: dot, bd: bd, bg: bg, label: label, st_bg: st_bg, st_fg: st_fg}

  ## A box on a touch screen

  @doc """
  A box of the map opened as a sheet from the bottom on a touch screen, as the design's phone does: its
  kind and state, its name and what it is, its numbers, "Focus on it" and "Open its page". The
  page under it keeps its place; the shade or Close shuts it.
  """
  attr(:node, :map, required: true)
  attr(:focus, :any, default: nil)

  def box_sheet(assigns) do
    tone = tone(assigns.node.state)
    mine? = assigns.focus == {:node, assigns.node.id}
    close = JS.push("sheet", value: %{box: ""})
    assigns = assign(assigns, tone: tone, mine?: mine?, close: close)

    ~H"""
    <div class="fixed inset-0 z-[70]" data-testid="control-box-sheet" data-id={@node.id}>
      <button
        type="button"
        phx-click={@close}
        aria-label={gettext("Close")}
        class="absolute inset-0 h-full w-full cursor-default border-0 bg-[rgba(23,22,26,0.42)]"
      ></button>
      <div
        role="dialog"
        aria-modal="true"
        aria-label={@node.name}
        phx-window-keydown={@close}
        phx-key="Escape"
        class="mk-in absolute inset-x-0 bottom-0 mx-auto max-h-[85vh] max-w-[560px] overflow-y-auto rounded-t-[24px] bg-white px-[18px] pt-2.5 pb-[22px] shadow-[0_-12px_40px_rgba(23,22,26,0.18)]"
      >
        <div class="mx-auto h-[5px] w-11 rounded-[3px] bg-[#dcdad3]"></div>
        <div class="mt-[17px] flex items-center justify-between gap-2">
          <span class="text-[10px] font-bold uppercase tracking-[0.1em] text-[#4f4bcc]">
            {@node.kind}
          </span>
          <span class="flex items-center gap-1.5">
            <Components.sample_chip :if={@node.sample?} title={sample_title(@node)} />
            <span
              class="inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-2.5 py-[3px] text-[10.5px] font-bold"
              style={"background: #{@tone.st_bg}; color: #{@tone.st_fg}"}
            >
              <span class="h-[5px] w-[5px] rounded-full" style={"background: #{@tone.dot}"}></span>
              {state_text(@node)}
            </span>
          </span>
        </div>
        <div class={[
          "mt-2 text-[19px] leading-tight font-semibold text-[#17161a]",
          Components.space_font()
        ]}>
          {@node.name}
        </div>
        <div :if={@node.note} class="mt-1 text-[13px] leading-normal font-medium text-[#5c5a54]">
          {@node.note}
        </div>
        <div class="mt-3 flex flex-col">
          <div
            :for={{key, value} <- @node.rows}
            class="flex min-h-[35px] items-center justify-between gap-3 border-t border-[#f4f3ef]"
          >
            <span class="text-[12.5px] font-semibold text-[#6f6d68]">{key}</span>
            <span class={["text-right text-xs font-semibold text-[#17161a]", Components.mono_font()]}>
              {value}
            </span>
          </div>
        </div>
        <div class="mt-4 flex gap-2">
          <button
            type="button"
            phx-click="focus"
            phx-value-focus={if @mine?, do: "", else: "node:" <> @node.id}
            class="mk-b2 h-[52px] flex-[1_1_0] cursor-pointer rounded-[15px] border border-[#ecebe6] bg-white text-sm font-bold text-[#3a382f]"
            data-testid="control-sheet-focus"
          >
            {if @mine?, do: gettext("Clear the focus"), else: gettext("Focus on it")}
          </button>
          <.link
            :if={@node.href}
            navigate={@node.href}
            class="mk-btn inline-flex h-[52px] flex-[1.35_1_0] items-center justify-center rounded-[15px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] text-sm font-bold text-white no-underline shadow-[0_5px_14px_rgba(79,75,204,0.28)]"
            data-testid="control-sheet-open"
          >
            {gettext("Open its page")}
          </.link>
        </div>
      </div>
    </div>
    """
  end

  ## The log

  @doc """
  The head of the log: its title and line, the live tail's button and the levels (`levels`, the
  segmented control's options). On a phone: "Events", the Live tail pill and the three levels.
  """
  attr(:levels, :list, required: true)
  attr(:level, :string, required: true)
  attr(:held, :any, default: nil)

  def log_head(assigns) do
    ~H"""
    <div
      class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-[18px] max-[640px]:hidden"
      data-testid="control-log-head"
    >
      <div class="flex items-center gap-[11px]">
        <span class="flex h-[34px] w-[34px] flex-none items-center justify-center rounded-[10px] bg-[#17161a] text-white">
          <Components.glyph name="list" size={16} />
        </span>
        <div>
          <h2 class={[
            "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]",
            Components.space_font()
          ]}>
            {gettext("Events and traces")}
          </h2>
          <div class="text-xs font-medium text-[#6f6d68]">
            {gettext(
              "Every run writes events. Press a row for its details, press a trace id to see the whole run as a timeline."
            )}
          </div>
        </div>
      </div>
      <div class="flex items-center gap-2">
        <button
          type="button"
          phx-click={if @held, do: "live_release", else: "live_hold"}
          aria-pressed={to_string(@held != nil)}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center gap-[7px] rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
          data-testid="control-tail"
        >
          <span class={[
            "h-[7px] w-[7px] rounded-full",
            (@held && "bg-[#e0a23a]") || "mk-pulse-g bg-[#1f9d6b]"
          ]}></span>
          {if @held, do: gettext("Paused. Go live"), else: gettext("Live tail. Pause")}
        </button>
        <Components.segmented
          options={@levels}
          value={@level}
          event="level"
          param="level"
          label={gettext("How serious")}
          testid="control-levels"
        />
      </div>
    </div>
    <div
      class="hidden flex-col gap-3 max-[640px]:flex"
      data-testid="control-phone-log-head"
    >
      <div class="flex items-center justify-between">
        <span class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Events")}
        </span>
        <button
          type="button"
          phx-click={if @held, do: "live_release", else: "live_hold"}
          class={[
            "relative inline-flex cursor-pointer items-center gap-[5px] rounded-[20px] border-0 px-[9px] py-[3px] text-[10.5px] font-bold after:absolute after:-inset-x-1 after:-inset-y-2.5 after:content-['']",
            (@held && "bg-[#fdf3dc] text-[#8a5a00]") || "bg-[#edf7f1] text-[#177a53]"
          ]}
        >
          <span class={[
            "h-[5px] w-[5px] rounded-full",
            (@held && "bg-[#e0a23a]") || "mk-pulse-g bg-[#1f9d6b]"
          ]}></span>
          {if @held, do: gettext("Paused"), else: gettext("Live tail")}
        </button>
      </div>
      <div class="flex gap-[7px] overflow-x-auto pb-0.5 [scrollbar-width:none]">
        <button
          :for={option <- Enum.drop(@levels, 1)}
          type="button"
          phx-click="level"
          phx-value-level={option.value}
          aria-pressed={to_string(option.value == @level)}
          class={[
            "inline-flex h-10 flex-none cursor-pointer items-center gap-1.5 rounded-[20px] border px-3 text-xs font-bold",
            (option.value == @level && "border-[#17161a] bg-[#17161a] text-white") ||
              "border-[#ecebe6] bg-white text-[#3a382f]"
          ]}
        >
          {option.label}
          <Components.count_loading :if={option.count == :loading} />
          <span :if={option.count not in [nil, :loading]} class="text-[10.5px] opacity-75">
            {option.count}
          </span>
        </button>
      </div>
    </div>
    """
  end

  @doc """
  The log's source chips (`sources`, `%{value:, label:, icon:, count:, on?:}`) and the chip of the
  box whose events it shows (`events_label`). The search and the selects above them are the gervaz
  filters of the log (`MishkaAutomationWeb.Templates.EventLog`).
  """
  attr(:sources, :list, required: true)
  attr(:events_label, :string, default: nil)

  def log_sources(assigns) do
    ~H"""
    <div
      class="flex flex-wrap items-center gap-1.5 px-5 pt-2.5 max-[640px]:hidden"
      data-testid="control-sources"
    >
      <button
        :for={source <- @sources}
        type="button"
        phx-click="source"
        phx-value-source={source.value}
        aria-pressed={to_string(source.on?)}
        class={[
          "inline-flex h-7 cursor-pointer items-center gap-1.5 rounded-lg border px-2.5 text-[11px] font-bold transition-[background] duration-150",
          (source.on? && "border-[#17161a] bg-[#17161a] text-white") ||
            "border-[#ecebe6] bg-white text-[#3a382f]"
        ]}
        data-testid={"control-source-#{source.value}"}
      >
        <Components.glyph name={source.icon} size={12} stroke="1.9" />
        {source.label}
        <Components.count_loading :if={source.count == :loading} />
        <span
          :if={source.count not in [nil, :loading]}
          class={["text-[10px] font-medium opacity-75", Components.mono_font()]}
          data-role="count"
        >
          {source.count}
        </span>
      </button>
      <button
        :if={@events_label}
        type="button"
        phx-click="events"
        phx-value-box=""
        aria-label={gettext("Show the events of everything again")}
        class="mk-in inline-flex h-7 cursor-pointer items-center gap-1.5 rounded-lg border border-[#c3c1f0] bg-[#f2f1fc] pr-[9px] pl-2.5 text-[11px] font-extrabold text-[#4f4bcc]"
        data-testid="control-events-chip"
      >
        {gettext("Only: {$name}", name: @events_label)}
        <Components.glyph name="x" size={12} stroke="2.2" />
      </button>
    </div>
    """
  end

  @doc """
  The bars over the log: the lines of each two seconds of the last two minutes, by level. With no
  line in them they say so: that nothing happened, or (`filtered?`, a filter is on) that nothing
  passes the filters.
  """
  attr(:bars, :list, required: true)
  attr(:zone, :string, required: true)
  attr(:held, :any, default: nil)
  attr(:filtered?, :boolean, default: false)

  def log_bars(assigns) do
    top = assigns.bars |> Enum.map(&(&1.info + &1.warn + &1.error)) |> Enum.max(fn -> 0 end)
    top = max(top, 4)
    last = length(assigns.bars) - 1

    axis =
      case assigns.bars do
        [] ->
          []

        bars ->
          clock = &Trace.clock(Enum.at(bars, &1).at, assigns.zone)
          [clock.(0), clock.(14), clock.(29), clock.(44), now_word(assigns.held, clock.(last))]
      end

    quiet? = Enum.all?(assigns.bars, &(&1.info + &1.warn + &1.error == 0))
    assigns = assign(assigns, top: top, last: last, axis: axis, quiet?: quiet?)

    ~H"""
    <div class="px-5 pt-3.5 max-[640px]:hidden" data-testid="control-bars">
      <div class="relative flex h-[41px] items-end gap-0.5 border-b border-[#ecebe6]">
        <span
          :if={@quiet?}
          class="absolute inset-x-0 bottom-2 text-center text-[11px] text-[#6f6d68]"
          data-testid="control-bars-quiet"
        >
          {if @filtered?,
            do: gettext("No event of the last two minutes passes these filters."),
            else: gettext("Nothing happened in the last two minutes.")}
        </span>
        <span
          :for={{bar, index} <- Enum.with_index(@bars)}
          class="flex flex-[1_1_0] flex-col-reverse"
          title={
            gettext("{$time}: {$count} events, {$errors} errors",
              time: Trace.clock(bar.at, @zone),
              count: bar.info + bar.warn + bar.error,
              errors: bar.error
            )
          }
          data-role="bar"
        >
          <span
            class="rounded-t-[1px] transition-[height] duration-400"
            style={"height: #{round(bar.info / @top * 34)}px; background: #{if index == @last and is_nil(@held), do: "#6d69e6", else: "#cfcdf3"}"}
          ></span>
          <span class="bg-[#e0a23a]" style={"height: #{round(bar.warn / @top * 34)}px"}></span>
          <span
            class="rounded-t-[1px] bg-[#c8546d]"
            style={"height: #{round(bar.error / @top * 34)}px"}
          ></span>
        </span>
      </div>
      <div class={["mt-1 flex justify-between text-[10px] text-[#6f6d68]", Components.mono_font()]}>
        <span :for={word <- @axis}>{word}</span>
      </div>
    </div>
    """
  end

  defp now_word(nil, _clock), do: gettext("now")
  defp now_word(_held, clock), do: gettext("{$time} · paused", time: clock)

  @doc "The head row of the log's table; the Time column says on hover the zone its times are in."
  attr(:zone, :string, default: nil)

  def log_table_head(assigns) do
    assigns = assign(assigns, :grid, @grid)

    ~H"""
    <div
      class="flex items-center border-y border-[#f0efea] bg-[#faf9f6] px-5 py-[9px] text-[11.5px] font-semibold text-[#5c5a54] max-[1100px]:hidden"
      data-testid="control-log-columns"
    >
      <span class="grid flex-auto gap-3" style={"grid-template-columns: #{@grid}"}>
        <span
          :if={@zone}
          title={gettext("Times in {$zone}", zone: @zone)}
          class="cursor-help"
          data-testid="control-log-zone"
        >
          {gettext("Time")}
        </span>
        <span :if={is_nil(@zone)}>{gettext("Time")}</span>
        <span>{gettext("Level")}</span>
        <span>{gettext("Source")}</span>
        <span>{gettext("Event")}</span>
        <span>{gettext("Done by")}</span>
        <span class="text-right">{gettext("Took")}</span>
      </span>
      <span class="w-[108px] flex-none text-right">{gettext("Trace")}</span>
    </div>
    """
  end

  @doc """
  The site a line of the log belongs to, for a master: a small chip with the site glyph and its
  name, the full name on hover.
  """
  attr(:name, :string, required: true)

  def line_site(assigns) do
    ~H"""
    <span
      title={gettext("Site: {$name}", name: @name)}
      class="inline-flex max-w-[150px] flex-none items-center gap-1 rounded-[6px] border border-[#dddbf5] bg-[#f4f3fd] px-1.5 py-px text-[10px] leading-[14px] font-semibold text-[#4f4bcc]"
      data-testid="control-line-site"
    >
      <Components.glyph name="server" size={10} class="flex-none" />
      <span class="truncate">{@name}</span>
    </span>
    """
  end

  @doc "Opens the details under the line `id`, or closes them, and closes every other line's."
  @spec toggle_more(String.t()) :: Phoenix.LiveView.JS.t()
  def toggle_more(id) do
    "[data-testid=control-line-more]:not(##{id}-more)"
    |> then(&JS.hide(to: &1))
    |> JS.toggle(to: "##{id}-more", in: "mk-in", display: "block")
  end

  @doc """
  One line of the log, as `MishkaAutomationWeb.Live.Admin.Dashboard.Control.Index` shapes it
  (`id`, `seq`, `time`, `level`, `source`, `message`, `who`, `took`, `site`, `trace`, `run_id`,
  `attrs`, `links`, `json`). A press opens its details under it, in the browser; its trace id
  opens the run as a trace.
  """
  attr(:id, :string, required: true)
  attr(:line, :map, required: true)

  def log_line(assigns) do
    toggle = toggle_more(assigns.id)

    assigns = assign(assigns, level: level_look(assigns.line.level), toggle: toggle, grid: @grid)

    ~H"""
    <div
      id={@id}
      class="cr-line border-b border-[#f4f3ef]"
      data-run={@line.run_id}
      data-testid="control-line"
      data-seq={@line.seq}
      data-level={@line.level}
      data-source={@line.source}
    >
      <div class="flex items-stretch max-[1100px]:hidden">
        <button
          type="button"
          phx-click={@toggle}
          aria-label={"#{@line.time} #{@level.label}: #{@line.message}"}
          class="mk-row grid min-w-0 flex-auto cursor-pointer items-center gap-3 border-0 bg-transparent py-[7px] pl-5 text-left"
          style={"grid-template-columns: #{@grid}; box-shadow: inset 3px 0 0 #{@level.edge}"}
        >
          <span class={["text-[11px] leading-[14.5px] text-[#5c5a54]", Components.mono_font()]}>
            {@line.time}
          </span>
          <span
            class="inline-flex items-center gap-1.5 text-[10.5px] font-extrabold uppercase tracking-[0.04em]"
            style={"color: #{@level.fg}"}
          >
            <span class="h-[7px] w-[7px] flex-none rounded-[2px]" style={"background: #{@level.dot}"}></span>
            {@level.label}
          </span>
          <span class="inline-flex items-center gap-1.5 whitespace-nowrap text-[11px] font-bold text-[#3a382f]">
            <Components.glyph name={source_icon(@line.source)} size={12} />
            {source_label(@line.source)}
          </span>
          <span class="flex min-w-0 items-center gap-[7px]">
            <.line_site :if={@line.site} name={@line.site} />
            <span
              class={[
                "truncate text-[11.5px] leading-[15px] font-medium",
                Components.mono_font()
              ]}
              style={"color: #{if @line.level == :debug, do: "#6f6d68", else: "#17161a"}"}
              data-role="message"
            >
              {@line.message}
            </span>
          </span>
          <span class="truncate text-[11px] font-semibold text-[#5c5a54]">{@line.who}</span>
          <span class={["text-right text-[10.5px] text-[#5c5a54]", Components.mono_font()]}>
            {@line.took}
          </span>
        </button>
        <span class="box-border flex w-32 flex-none items-center justify-end pr-5 pl-3">
          <button
            type="button"
            phx-click="trace"
            phx-value-run={@line.run_id}
            aria-label={gettext("Open or close trace {$id}", id: @line.trace)}
            title={gettext("Open this run as a trace")}
            class={[
              "cr-tr cursor-pointer rounded-md border border-[#e2e0d9] bg-white px-1.5 py-0.5 text-[10px] !leading-[13px] font-semibold text-[#4f4bcc]",
              Components.mono_font()
            ]}
            data-testid="control-line-trace"
          >
            {@line.trace}
          </button>
        </span>
      </div>
      <button
        type="button"
        phx-click={@toggle}
        class="hidden w-full cursor-pointer border-0 bg-transparent px-3 py-[9px] text-left max-[1100px]:block"
        style={"box-shadow: inset 3px 0 0 #{@level.edge}"}
        aria-label={"#{@line.time} #{@level.label}: #{@line.message}"}
      >
        <span class="flex items-center gap-[7px] text-[10px] text-[#6f6d68]">
          <span class={Components.mono_font()}>{@line.time}</span>
          <span class="font-extrabold" style={"color: #{@level.fg}"}>{@level.label}</span>
          <span class="font-bold text-[#3a382f]">{source_word(@line.source)}</span>
          <.line_site :if={@line.site} name={@line.site} />
          <span class="flex-auto"></span>
          <span class={["text-[#4f4bcc]", Components.mono_font()]}>{@line.trace}</span>
        </span>
        <span class="mt-[3px] block text-xs leading-[1.4] font-semibold text-[#17161a]">
          {@line.message}
        </span>
      </button>
      <div
        id={"#{@id}-more"}
        class="mx-5 mb-3 ml-[23px] hidden rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3.5 py-3 max-[640px]:mx-3"
        data-testid="control-line-more"
      >
        <div class="text-xs leading-normal font-medium text-[#17161a]">{@line.message}</div>
        <div class="mt-2.5 grid grid-cols-4 gap-x-3.5 gap-y-1.5 max-[640px]:grid-cols-2">
          <div :for={{key, value} <- @line.attrs} class="min-w-0">
            <div class="text-[10px] font-semibold text-[#8a877f]">{key}</div>
            <div class={[
              "truncate text-[11px] font-semibold text-[#17161a]",
              Components.mono_font()
            ]}>
              {value}
            </div>
          </div>
        </div>
        <div class="mt-3 flex flex-wrap gap-1.5">
          <Components.action_button
            :for={{label, href, icon} <- @line.links}
            navigate={href}
            icon={icon}
            icon_size={12}
            class="!h-[30px] !px-2.5 !text-[11px] max-[640px]:!h-10 max-[640px]:!text-xs"
          >
            {label}
          </Components.action_button>
          <Components.action_button
            icon="route"
            icon_size={12}
            phx-click="trace"
            phx-value-run={@line.run_id}
            phx-value-open="true"
            class="!h-[30px] !border-[#c3c1f0] !px-2.5 !text-[11px] !text-[#4f4bcc] max-[640px]:!h-10 max-[640px]:!text-xs"
            data-testid="control-line-trace"
          >
            {gettext("Show the whole run as a trace")}
          </Components.action_button>
          <Components.action_button
            icon="copy"
            icon_size={12}
            phx-click={LivePage.copy(@line.json)}
            aria-label={gettext("Copy event {$seq} as JSON", seq: @line.seq)}
            class="!h-[30px] !px-2.5 !text-[11px] max-[640px]:!h-10 max-[640px]:!text-xs"
            data-testid="control-line-copy"
          >
            {gettext("Copy as JSON")}
          </Components.action_button>
        </div>
      </div>
    </div>
    """
  end

  @doc "The look of a level: its word, dot, ink and the edge of its row."
  @spec level_look(atom()) :: map()
  def level_look(:debug),
    do: %{label: gettext("Debug"), dot: "#a8a5a0", fg: "#6f6d68", edge: "transparent"}

  def level_look(:warn),
    do: %{label: gettext("Warn"), dot: "#e0a23a", fg: "#8a5a00", edge: "#e0a23a"}

  def level_look(:error),
    do: %{label: gettext("Error"), dot: "#c8546d", fg: "#a23a52", edge: "#c8546d"}

  def level_look(_info),
    do: %{label: gettext("Info"), dot: "#6d69e6", fg: "#4f4bcc", edge: "transparent"}

  @doc "The word of a source, as its chip says it."
  @spec source_label(atom()) :: String.t()
  def source_label(:run), do: gettext("Runs")
  def source_label(:step), do: gettext("Steps")
  def source_label(:model), do: gettext("Models")
  def source_label(:tool), do: gettext("Tools")
  def source_label(:check), do: gettext("Checks")
  def source_label(:decision), do: gettext("Decisions")
  def source_label(:channel), do: gettext("Channels")
  def source_label(:agent), do: gettext("Coding agents")
  def source_label(:system), do: gettext("System")
  def source_label(key), do: added(key, :label) || source_label(:system)

  @doc "The word of one line's source, as a phone row says it."
  @spec source_word(atom()) :: String.t()
  def source_word(:run), do: gettext("Run")
  def source_word(:step), do: gettext("Step")
  def source_word(:model), do: gettext("Model")
  def source_word(:tool), do: gettext("Tool")
  def source_word(:check), do: gettext("Check")
  def source_word(:decision), do: gettext("Decision")
  def source_word(:channel), do: gettext("Channel")
  def source_word(:agent), do: gettext("Coding agent")
  def source_word(:system), do: gettext("System")
  def source_word(key), do: added(key, :word) || source_word(:system)

  @doc "The icon of a source."
  @spec source_icon(atom()) :: String.t()
  def source_icon(:run), do: "play"
  def source_icon(:step), do: "list"
  def source_icon(:model), do: "spark"
  def source_icon(:tool), do: "plug"
  def source_icon(:check), do: "shield"
  def source_icon(:decision), do: "user"
  def source_icon(:channel), do: "chat"
  def source_icon(:agent), do: "code"
  def source_icon(:system), do: "cog"
  def source_icon(key), do: added(key, :icon) || source_icon(:system)

  # A source a plugin added (`MishkaAutomation.Run.LogSources`), the saved receipts among them.
  defp added(key, field), do: (LogSources.find(key) || %{})[field]

  @doc """
  What could not be read, in the rose bar the design gives a failed read, with Try again
  (`event`, pushed to the page). What is shown around it stays as it was.
  """
  attr(:text, :string, required: true)
  attr(:event, :string, required: true)
  attr(:testid, :string, required: true)
  attr(:class, :any, default: nil)

  def not_read(assigns) do
    ~H"""
    <div
      role="alert"
      class={[
        "mk-in flex flex-wrap items-center gap-3 rounded-xl border border-[#f0d5dc] bg-[#fdf4f6] px-3.5 py-2.5",
        @class
      ]}
      data-testid={@testid}
    >
      <span class="h-2 w-2 flex-none rounded-full bg-[#c8546d]"></span>
      <span class="flex-auto text-[12.5px] font-semibold text-[#a23a52]">{@text}</span>
      <button
        type="button"
        phx-click={@event}
        class="mk-b2 inline-flex h-[30px] cursor-pointer items-center rounded-[10px] border border-[#f0d5dc] bg-white px-[13px] text-xs font-bold text-[#a23a52]"
        data-testid={@testid <> "-retry"}
      >
        {gettext("Try again")}
      </button>
    </div>
    """
  end

  @doc """
  The log's foot: how many lines it shows of how many (left out while it shows none, where the
  log's empty state speaks), "Show 40 more" while more wait, and "Load older events", which reads
  an older window (`older`, the words of that window, nil at the longest).
  """
  attr(:shown, :integer, required: true)
  attr(:matched, :integer, required: true)
  attr(:total, :any, required: true)
  attr(:window, :string, required: true)
  attr(:more?, :boolean, default: false)
  attr(:older, :string, default: nil)
  attr(:page, :integer, required: true)

  def log_foot(assigns) do
    ~H"""
    <div
      class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-3 pb-3.5 max-[640px]:px-0"
      data-testid="control-log-foot"
    >
      <div class="flex flex-wrap items-center gap-2 text-xs font-medium text-[#6f6d68]">
        <span :if={@shown > 0} data-testid="control-log-count">
          {gettext("Showing {$shown} of {$matched} events · {$window} · {$total} before the filters",
            shown: min(@shown, @matched),
            matched: @matched,
            window: @window,
            total: @total
          )}
        </span>
        <Components.action_button
          :if={@more?}
          phx-click="more"
          class="!h-7 !px-2.5 !text-[11px] max-[640px]:!h-10 max-[640px]:!text-xs"
          data-testid="control-log-more"
        >
          {gettext("Show {$count} more", count: @page)}
        </Components.action_button>
        <Components.action_button
          :if={@older}
          phx-click="older"
          title={@older}
          class="!h-7 !px-2.5 !text-[11px] max-[640px]:!h-10 max-[640px]:!text-xs"
          data-testid="control-log-older"
        >
          {gettext("Load older events")}
        </Components.action_button>
      </div>
    </div>
    """
  end

  @doc """
  What the log says when it shows no line: "No event matches" with "Clear the filters" when the
  filters hide every line, or, when nothing at all happened in its window (`quiet?`), that the
  site is quiet, with nothing to clear.
  """
  attr(:text, :string, required: true)
  attr(:quiet?, :boolean, default: false)

  def log_empty(assigns) do
    ~H"""
    <div
      class="flex flex-col items-center gap-1.5 px-5 py-[38px] text-center"
      data-testid="control-log-empty"
    >
      <span class="flex h-10 w-10 flex-none items-center justify-center rounded-[10px] bg-[#f2f1ec] text-[#5c5a54]">
        <Components.glyph name="search" size={18} />
      </span>
      <div class="text-[13.5px] font-bold text-[#17161a]" data-testid="control-log-empty-title">
        {if @quiet?, do: gettext("Nothing happened yet"), else: gettext("No event matches")}
      </div>
      <div
        class="min-w-0 max-w-[min(420px,100%)] text-xs font-medium text-[#6f6d68] [overflow-wrap:anywhere]"
        data-testid="control-log-empty-text"
      >
        {@text}
      </div>
      <Components.action_button
        :if={!@quiet?}
        phx-click="clear_filters"
        class="mt-1.5 !h-8 max-[640px]:!h-10"
        data-testid="control-log-clear"
      >
        {gettext("Clear the filters")}
      </Components.action_button>
    </div>
    """
  end

  ## The trace

  @doc """
  The short note in the trace's place when the address names a run the reader cannot see: gone,
  or in a site or a project not theirs, in the words of One run's page.
  """
  def trace_gone(assigns) do
    ~H"""
    <div
      role="status"
      class="mk-in mx-5 mt-3.5 flex flex-wrap items-center gap-2.5 rounded-[14px] border border-[#ecebe6] bg-[#faf9f6] px-4 py-3 max-[640px]:mx-3 max-[640px]:px-3"
      data-testid="control-trace-gone"
    >
      <span class="text-[13px] font-semibold text-[#17161a]">{gettext("This run is not here")}</span>
      <span class="text-xs font-medium text-[#6f6d68]">
        {gettext(
          "It may have been deleted, it belongs to a project you cannot see, or it was a try, which is not kept once its page is closed."
        )}
      </span>
      <span class="flex-auto"></span>
      <Components.action_button
        variant={:icon}
        icon="x"
        label={gettext("Close the trace")}
        phx-click="trace"
        phx-value-run=""
        class="!bg-white"
        data-testid="control-trace-gone-close"
      />
    </div>
    """
  end

  @doc "One run as a trace (`MishkaAutomationWeb.Control.Trace.build/2`), over the log."
  attr(:trace, :map, required: true)
  attr(:only?, :boolean, default: false)

  def trace(assigns) do
    assigns =
      assign(assigns,
        pill: trace_pill(assigns.trace.state),
        line: assigns.trace.stats |> Enum.map(& &1.value) |> phone_line()
      )

    ~H"""
    <div class="max-[640px]:fixed max-[640px]:inset-0 max-[640px]:z-[70]">
      <button
        type="button"
        phx-click="trace"
        phx-value-run=""
        aria-label={gettext("Close the trace")}
        class="hidden h-full w-full cursor-default border-0 bg-[rgba(23,22,26,0.42)] max-[640px]:absolute max-[640px]:inset-0 max-[640px]:block"
      ></button>
      <div
        role="region"
        aria-label={gettext("Trace {$id}", id: @trace.id)}
        phx-window-keydown="trace"
        phx-key="Escape"
        phx-value-run=""
        class="mk-in mx-5 mt-3.5 rounded-[14px] border border-[#dcdaf7] bg-[#faf9ff] px-4 py-3.5 max-[640px]:absolute max-[640px]:inset-x-0 max-[640px]:bottom-0 max-[640px]:m-0 max-[640px]:max-h-[85vh] max-[640px]:overflow-y-auto max-[640px]:rounded-none max-[640px]:rounded-t-[24px] max-[640px]:border-0 max-[640px]:bg-white max-[640px]:px-[18px] max-[640px]:pt-2.5 max-[640px]:pb-[22px]"
        data-testid="control-trace"
        data-run={@trace.run_id}
      >
        <div class="hidden max-[640px]:block" data-testid="control-trace-phone">
          <div class="mx-auto h-[5px] w-11 rounded-[3px] bg-[#dcdad3]"></div>
          <div class="mt-[14px] flex items-center justify-between gap-2">
            <span class={[
              "rounded-[7px] bg-[#17161a] px-2 py-[3px] text-[11px] font-semibold text-white",
              Components.mono_font()
            ]}>
              {@trace.id}
            </span>
            <span
              class="inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-2.5 py-[3px] text-[10.5px] font-bold"
              style={"background: #{@pill.bg}; color: #{@pill.fg}"}
            >
              <span class="h-[5px] w-[5px] rounded-full" style={"background: #{@pill.dot}"}></span>
              {@pill.label}
            </span>
          </div>
          <div class={[
            "mt-2 text-lg leading-tight font-semibold text-[#17161a]",
            Components.space_font()
          ]}>
            {@trace.title}
          </div>
          <div class={["mt-1 text-[11px] text-[#5c5a54]", Components.mono_font()]}>{@line}</div>
          <div class="mt-3 flex flex-col gap-2.5">
            <.phone_span :for={row <- @trace.rows} row={row} />
          </div>
          <div class="mt-4 flex gap-2">
            <button
              type="button"
              phx-click="trace"
              phx-value-run=""
              class="mk-b2 h-[52px] flex-[1_1_0] cursor-pointer rounded-[15px] border border-[#ecebe6] bg-white text-sm font-bold text-[#3a382f]"
            >
              {gettext("Close")}
            </button>
            <.link
              navigate={MishkaAutomationWeb.Run.Page.path(@trace.run_id, %{})}
              class="mk-btn inline-flex h-[52px] flex-[1.35_1_0] items-center justify-center rounded-[15px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] text-sm font-bold text-white no-underline shadow-[0_5px_14px_rgba(79,75,204,0.28)]"
            >
              {gettext("Open the run")}
            </.link>
          </div>
        </div>
        <div class="flex flex-wrap items-center gap-2.5 max-[640px]:hidden">
          <span class={[
            "rounded-[7px] bg-[#17161a] px-2 py-[3px] text-[11px] font-semibold text-white",
            Components.mono_font()
          ]}>
            {@trace.id}
          </span>
          <span
            class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}
            data-testid="control-trace-title"
          >
            {@trace.title}
          </span>
          <span
            class="inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-2.5 py-[3px] text-[10.5px] font-bold"
            style={"background: #{@pill.bg}; color: #{@pill.fg}"}
            data-testid="control-trace-state"
            data-state={@trace.state}
          >
            <span
              class={["h-1.5 w-1.5 rounded-full", @pill.pulse]}
              style={"background: #{@pill.dot}"}
            ></span>
            {@pill.label}
          </span>
          <Components.sandbox_tag :if={@trace.sandbox?} testid="control-trace-sandbox" />
          <span class="flex-auto"></span>
          <Components.action_button
            icon="filter"
            icon_size={12}
            phx-click="trace_only"
            aria-pressed={to_string(@only?)}
            class={[
              "!h-[30px] !px-2.5 !text-[11px]",
              @only? && "!border-[#c3c1f0] !bg-[#f2f1fc] !text-[#4f4bcc]"
            ]}
            data-testid="control-trace-only"
          >
            {gettext("Only its events")}
          </Components.action_button>
          <Components.action_button
            icon="copy"
            icon_size={12}
            phx-click={LivePage.copy(@trace.id)}
            class="!h-[30px] !px-2.5 !text-[11px] max-[640px]:!h-10 max-[640px]:!text-xs"
            data-testid="control-trace-copy"
          >
            {gettext("Copy the id")}
          </Components.action_button>
          <Components.action_button
            icon="ext"
            icon_size={12}
            navigate={MishkaAutomationWeb.Run.Page.path(@trace.run_id, %{})}
            class="!h-[30px] !border-[#c3c1f0] !px-2.5 !text-[11px] !text-[#4f4bcc] max-[640px]:!h-10 max-[640px]:!text-xs"
            data-testid="control-trace-run"
          >
            {gettext("Open the run")}
          </Components.action_button>
          <Components.action_button
            variant={:icon}
            icon="x"
            label={gettext("Close the trace")}
            phx-click="trace"
            phx-value-run=""
            class="!bg-white"
            data-testid="control-trace-close"
          />
        </div>
        <div
          class="mt-2.5 flex flex-wrap gap-1.5 max-[640px]:hidden"
          data-testid="control-trace-stats"
        >
          <span
            :for={stat <- @trace.stats}
            class="inline-flex items-center gap-1.5 whitespace-nowrap rounded-[7px] border border-[#ecebe6] bg-white px-2 py-[3px] text-[11px] font-semibold text-[#3a382f]"
            data-role="stat"
          >
            <span class="text-[#6f6d68]">{stat.key}</span>
            <span class={["font-semibold text-[#17161a]", Components.mono_font()]}>{stat.value}</span>
          </span>
        </div>
        <div class="overflow-x-auto max-[640px]:hidden">
          <div class="min-w-[640px]">
            <div class={[
              "mt-3 grid grid-cols-[250px_minmax(0,1fr)_190px] gap-3 text-[10px] text-[#6f6d68]",
              Components.mono_font()
            ]}>
              <span class="font-['Manrope',sans-serif] font-bold">{gettext("Span")}</span>
              <span class="flex justify-between">
                <span :for={tick <- @trace.ticks}>{tick}</span>
              </span>
              <span class="text-right font-['Manrope',sans-serif] font-bold">
                {gettext("What it did")}
              </span>
            </div>
            <div class="mt-1 flex flex-col">
              <.span_row :for={row <- @trace.rows} row={row} now={@trace.now} />
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # The phone's one line under the trace's title: when it started, how long it took, its calls and
  # its cost, as the design's sheet says them.
  defp phone_line([started, took, _steps, calls, _tokens, cost | _rest]),
    do:
      Enum.join(
        [
          started,
          took,
          gettext(".input {$count :number}\n.match $count\none {{1 call}}\n* {{{$count} calls}}",
            count: String.to_integer(calls)
          ),
          cost
        ],
        " · "
      )

  defp phone_line(values), do: Enum.join(values, " · ")

  attr(:row, :map, required: true)

  defp phone_span(assigns) do
    assigns = assign(assigns, :look, Trace.look(assigns.row.state))

    ~H"""
    <.span_link
      href={@row.href}
      class={["-my-1 block py-1 text-inherit no-underline", @row.child? && "pl-4"]}
    >
      <span class="flex items-baseline justify-between gap-3" data-testid="control-phone-span">
        <span
          class={["min-w-0 truncate", @row.child? && Components.mono_font()]}
          style={"font-size: #{if @row.child?, do: "11px", else: "12.5px"}; font-weight: #{if @row.child?, do: 500, else: 700}; color: #{if @row.child?, do: "#3a382f", else: "#17161a"}"}
        >
          {@row.name}
        </span>
        <span
          class={["flex-none text-[10px]", Components.mono_font()]}
          style={"color: #{note_ink(@row.state)}"}
        >
          {@row.note}
        </span>
      </span>
      <span
        class="relative mt-1 block rounded bg-[#f0effa]"
        style={"height: #{if @row.child?, do: "6px", else: "10px"}"}
      >
        <span
          class={[
            "absolute top-0 bottom-0 box-border min-w-[3px] rounded",
            @look.moving? && "mk-stripes"
          ]}
          style={"left: #{@row.left}%; width: #{@row.width}%; background-color: #{@look.bg}; border: #{@look.border}"}
        ></span>
      </span>
    </.span_link>
    """
  end

  attr(:row, :map, required: true)
  attr(:now, :any, default: nil)

  defp span_row(assigns) do
    row = assigns.row
    look = Trace.look(row.state)
    {tile, ink} = Trace.tile(row.kind)
    assigns = assign(assigns, look: look, tile: tile, ink: ink)

    ~H"""
    <.span_link
      href={@row.href}
      class="cr-span grid grid-cols-[250px_minmax(0,1fr)_190px] items-center gap-3 rounded-md border-t border-[#ecebf7] text-inherit no-underline"
      style={"min-height: #{if @row.child?, do: "24px", else: "30px"}"}
    >
      <span
        class="flex min-w-0 items-center gap-[7px]"
        style={"padding-left: #{if @row.child?, do: "30px", else: "4px"}"}
        data-testid="control-span"
        data-kind={@row.kind}
        data-state={@row.state}
      >
        <span
          class="flex flex-none items-center justify-center rounded-md"
          style={"width: #{if @row.child?, do: "16px", else: "20px"}; height: #{if @row.child?, do: "16px", else: "20px"}; background: #{@tile}; color: #{@ink}"}
        >
          <Components.glyph name={@row.icon} size={11} stroke="2" />
        </span>
        <span
          class={["truncate", @row.child? && Components.mono_font()]}
          style={"font-size: #{if @row.child?, do: "11px", else: "12px"}; font-weight: #{if @row.child?, do: 500, else: 700}; color: #{if @row.state in [:todo, :skip], do: "#8a877f", else: "#17161a"}"}
        >
          {@row.name}
        </span>
      </span>
      <span
        class="relative rounded"
        style={"height: #{if @row.child?, do: "8px", else: "14px"}; background: #{if @row.child?, do: "transparent", else: "#f0effa"}"}
      >
        <span
          class={[
            "absolute top-0 bottom-0 box-border min-w-[3px] rounded",
            @look.moving? && "mk-stripes"
          ]}
          style={"left: #{@row.left}%; width: #{@row.width}%; background-color: #{@look.bg}; border: #{@look.border}"}
        ></span>
        <span
          :if={@now && !@row.child? && @row.state in [:run, :wait]}
          class="absolute -top-[3px] -bottom-[3px] w-0.5 rounded-[1px] bg-[#17161a]"
          style={"left: calc(#{@now}% - 2px)"}
        ></span>
      </span>
      <span
        class={["truncate text-right text-[10.5px] font-medium", Components.mono_font()]}
        style={"color: #{note_ink(@row.state)}"}
      >
        {@row.note}
      </span>
    </.span_link>
    """
  end

  attr(:href, :string, default: nil)
  attr(:class, :any, default: nil)
  attr(:style, :string, default: nil)
  slot(:inner_block, required: true)

  defp span_link(%{href: href} = assigns) when is_binary(href) do
    ~H"""
    <.link navigate={@href} class={@class} style={@style}>{render_slot(@inner_block)}</.link>
    """
  end

  defp span_link(assigns) do
    ~H"""
    <div class={@class} style={@style}>{render_slot(@inner_block)}</div>
    """
  end

  defp note_ink(:fail), do: "#a23a52"
  defp note_ink(state) when state in [:wait, :warned], do: "#8a5a00"
  defp note_ink(_state), do: "#5c5a54"

  defp trace_pill(:run),
    do: %{
      label: gettext("Running"),
      bg: "#f2f1fc",
      fg: "#4f4bcc",
      dot: "#6d69e6",
      pulse: "mk-pulse-i"
    }

  defp trace_pill(:wait),
    do: %{
      label: gettext("Waits for a person"),
      bg: "#fdf3dc",
      fg: "#8a5a00",
      dot: "#e0a23a",
      pulse: "mk-pulse-a"
    }

  defp trace_pill(:needs),
    do: %{
      label: gettext("Waits: something is off"),
      bg: "#fdf3dc",
      fg: "#8a5a00",
      dot: "#e0a23a",
      pulse: nil
    }

  defp trace_pill(:held),
    do: %{
      label: gettext("Waits its turn"),
      bg: "#f2f1ec",
      fg: "#5c5a54",
      dot: "#a8a5a0",
      pulse: nil
    }

  defp trace_pill(:fail),
    do: %{label: gettext("Failed"), bg: "#fbeef1", fg: "#a23a52", dot: "#c8546d", pulse: nil}

  defp trace_pill(:stopped),
    do: %{label: gettext("Stopped"), bg: "#f2f1ec", fg: "#5c5a54", dot: "#a8a5a0", pulse: nil}

  defp trace_pill(:skipped),
    do: %{label: gettext("Skipped"), bg: "#f2f1ec", fg: "#5c5a54", dot: "#a8a5a0", pulse: nil}

  defp trace_pill(:warned),
    do: %{
      label: gettext("Finished with a warning"),
      bg: "#fdf3dc",
      fg: "#8a5a00",
      dot: "#e0a23a",
      pulse: nil
    }

  defp trace_pill(_ok),
    do: %{
      label: gettext("Finished well"),
      bg: "#edf7f1",
      fg: "#177a53",
      dot: "#1f9d6b",
      pulse: nil
    }
end
