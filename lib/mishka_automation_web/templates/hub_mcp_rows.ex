# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.HubMcpRows do
  @moduledoc """
  The rows of the hub page's "Made here" (#188, design board Hub), the template of
  `MishkaAutomation.HubMcp`'s `:hub_mcps` table: one row an MCP a site made, by name. Each row has
  its name and what it is for, its address with Copy, its count of tools and how they are sent
  (Search or Full list, `MishkaAutomation.Hub.Page.McpPage.reach/2`, its picks and its whole
  sections, from the catalogue in memory), who may use it (a chip:
  Staff, N people, Everyone), its live keys and sign-ins, its calls today and whether it is on or
  paused, or closed by a master (an MCP open to anyone on a site a master closed to MCPs without
  sign-in: no Pause or Resume until a master opens it again); for a master on All sites also its
  site. Open goes to its page; for the hub's manage
  area Pause, Resume and Archive send the hub page `hub_mcp_pause`, `hub_mcp_resume` and
  `hub_mcp_ask_remove`.

  Below 980px a row stacks: its name over its numbers, its buttons last.

  ## Test ids

  `hub-mcp-row` (with `data-key` and `data-state`: `on`, `paused` or `closed`), `hub-mcp-name`, `hub-mcp-address`,
  `hub-mcp-copy`, `hub-mcp-tools` (`data-count`, `data-mode`) with `hub-mcp-mode`, `hub-mcp-access`, `hub-mcp-keys`, `hub-mcp-calls`,
  `hub-mcp-state`, `hub-mcp-open`, `hub-mcp-pause`, `hub-mcp-resume`, `hub-mcp-remove`,
  `hub-mcp-restore`, `hub-mcp-permanent-destroy`, `hub-mcp-segment-archived`, `hub-mcp-site`,
  `hub-mcp-skeleton`, `hub-mcp-empty`.

  ## Archived

  Archived (the table's archive, `MishkaAutomation.HubMcp` is on `AshArchival`) lists the archived
  MCPs, in the words of the CMS's own archived lists; a row there has Restore (`hub_mcp_restore`,
  back paused) and Delete permanently (`hub_mcp_ask_permanent_destroy`) for the hub's manage
  area: a site's admin on their own site, a master on any site, with its site named.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Hub.Page.McpPage
  alias MishkaAutomationWeb.{Components, PageFilters, Routes}
  alias MishkaAutomationWeb.Hub.McpWindow
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.LivePage
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @grid "grid-cols-[minmax(0,1.5fr)_minmax(0,1.2fr)_52px_minmax(104px,auto)_52px_92px_minmax(84px,auto)_112px]"
  @square "mk-b2 inline-flex size-8 flex-none cursor-pointer items-center justify-center rounded-lg border border-[#ecebe6] bg-[#faf9f6] text-[#5c5a54] no-underline max-[640px]:size-11"
  @square_danger "mk-b2 inline-flex size-8 flex-none cursor-pointer items-center justify-center rounded-lg border border-[#f0dcd8] bg-[#fdf3f1] text-[#c0473d] max-[640px]:size-11"

  @impl true
  def name, do: :hub_mcp_rows

  @impl true
  def label, do: gettext("Made here")

  @impl true
  def icon, do: "grid"

  @impl true
  def description, do: gettext("One row an MCP a site made on the hub")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:grid, @grid)
      |> assign(:archived?, state.archive_status == :archived)
      |> assign(:shown, Helpers.filter_value(state, :state) || "all")
      |> assign(:counts, Map.get(state.filter_counts || %{}, :state) || %{})
      |> assign(:segments, segments())

    ~H"""
    <div id={@static.id} data-testid="hub-mcp-table">
      <div class="flex flex-wrap items-start justify-between gap-3 px-5 pt-[18px] pb-3">
        <div class="min-w-0">
          <h2 class={["m-0 text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Made here")}
          </h2>
          <p class="m-0 mt-0.5 text-xs font-medium text-[#6f6d68]">
            {gettext(
              "Made by the admins of this site. A person sees only the MCPs of their own site."
            )}
          </p>
        </div>
        <form
          id={"#{@static.id}-filter"}
          phx-change="filter"
          phx-submit="filter"
          phx-target={@myself}
        >
          <fieldset
            class="relative m-0 flex gap-[3px] rounded-[10px] border border-[#ecebe6] bg-[#f6f5f2] p-[3px]"
            data-testid="hub-mcp-segments"
          >
            <legend class="sr-only">{gettext("Show")}</legend>
            <label
              :for={{value, label} <- @segments}
              data-testid={"hub-mcp-segment-" <> value}
              class={[
                "relative flex h-7 cursor-pointer items-center gap-1.5 rounded-[7px] px-3 text-[11.5px] font-bold whitespace-nowrap transition-colors max-[640px]:h-11 has-focus-visible:ring-2 has-focus-visible:ring-[#c3c1f0]",
                ((!@archived? and value == @shown) &&
                   "bg-white text-[#17161a] shadow-[0_1px_2px_rgba(30,28,24,0.1)]") ||
                  "text-[#6f6d68]"
              ]}
              phx-click={
                @archived? && JS.push("archive_filter", value: %{status: "active"}, target: @myself)
              }
            >
              <input
                type="radio"
                name="state"
                value={value}
                checked={!@archived? and value == @shown}
                class="sr-only"
              />
              {label}
              <span
                :if={is_integer(@counts[value])}
                class={[
                  "rounded-[20px] px-1.5 text-[10px] font-extrabold",
                  ((!@archived? and value == @shown) && "bg-[#eeedfb] text-[#4f4bcc]") ||
                    "bg-[#ebeae5] text-[#6f6d68]"
                ]}
              >
                {Localized.number(@counts[value])}
              </span>
            </label>
            <button
              :if={@state.supports_archive}
              type="button"
              phx-click={
                JS.push("archive_filter",
                  value: %{status: (@archived? && "active") || "archived"},
                  target: @myself
                )
              }
              aria-pressed={to_string(@archived?)}
              data-testid="hub-mcp-segment-archived"
              class={[
                "relative flex h-7 cursor-pointer items-center gap-1.5 rounded-[7px] border-0 px-3 text-[11.5px] font-bold whitespace-nowrap max-[640px]:h-11",
                (@archived? && "bg-white text-[#17161a] shadow-[0_1px_2px_rgba(30,28,24,0.1)]") ||
                  "bg-transparent text-[#6f6d68]"
              ]}
            >
              {gettext("Archived")}
            </button>
          </fieldset>
        </form>
        <PageFilters.site
          table={%{state: @state, static: @static, myself: @myself}}
          class={PageFilters.beside()}
          testid="hub-mcp-site-filter"
        />
      </div>
      <div class={[
        "grid gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2 text-[10.5px] font-bold whitespace-nowrap uppercase tracking-[0.08em] text-[#8a877f] max-[980px]:hidden",
        @grid
      ]}>
        <span>{gettext("MCP")}</span>
        <span>{gettext("Address")}</span>
        <span class="text-right">{gettext("Tools")}</span>
        <span>{gettext("Who may use it")}</span>
        <span class="text-right" title={gettext("Live keys and agent sign-ins")}>
          {gettext("Keys")}
        </span>
        <span class="text-right" title={gettext("Calls since midnight, on the site's clock")}>
          {gettext("Calls today")}
        </span>
        <span>{gettext("State")}</span>
        <span class="sr-only">{gettext("Actions")}</span>
      </div>

      <div
        :if={@loading?}
        class="mk-late flex flex-col gap-2 px-5 py-3"
        data-testid="hub-mcp-skeleton"
      >
        <span :for={_ <- 1..2} class="mk-skel h-[50px] rounded-xl"></span>
      </div>

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div id={"#{@static.id}-rows"} phx-update="stream" class={[@loading? && "mk-stale"]}>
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
        class="mx-5 my-4 rounded-xl border border-dashed border-[#e1dfd8] px-4 py-6 text-center"
        data-testid="hub-mcp-empty"
      >
        <div class={["text-[14px] font-semibold text-[#17161a]", Components.space_font()]}>
          {(@archived? && gettext("No archived MCP")) ||
            (@shown == "all" && gettext("No MCP made here yet")) || gettext("No MCP matches")}
        </div>
        <div :if={@archived?} class="mt-1 text-xs font-medium text-[#6f6d68]">
          {gettext("An archived MCP waits here: restore it, or delete it permanently.")}
        </div>
        <div :if={!@archived?} class="mt-1 text-xs font-medium text-[#6f6d68]">
          {gettext(
            "Make one with the tools you pick and the people who may use it. It gets its own address."
          )}
        </div>
      </div>

      <div :if={@state.has_more?} class="flex justify-center py-3">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show more MCPs")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      <div class="flex items-center gap-2 px-5 py-[11px] text-[11.5px] font-medium text-[#6f6d68]">
        <span class="h-1.5 w-1.5 rounded-full bg-[#2fa36b]"></span>
        {gettext(
          "Updates as it happens: a new MCP, a pause or a key shows here at once, on every admin page."
        )}
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  defp segments,
    do: [{"all", gettext("All")}, {"on", gettext("On")}, {"paused", gettext("Paused")}]

  @impl true
  def render_item(assigns) do
    mcp = assigns.record
    numbers = numbers(mcp)

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(square: @square, square_danger: @square_danger)
      |> assign(:new?, TableTemplate.just_arrived?(mcp))
      |> assign(:site, MishkaAutomationWeb.Helpers.row_site(mcp, assigns.state))
      |> assign(:paused?, not is_nil(mcp.paused_at))
      |> assign(:archived?, not is_nil(mcp.archived_at))
      |> assign(:closed?, McpPage.closed?(mcp))
      |> assign(:numbers, numbers)
      |> assign(:reach, McpPage.reach(mcp, assigns.state.current_user))
      |> assign(:path, "/mcp/" <> mcp.key)
      |> assign(:page, Routes.hub_mcp_path(mcp.key, site: mcp.site_id))
      |> assign(:access, McpWindow.access_text(mcp.access, listed(mcp), McpPage.closed?(mcp)))
      |> assign(:manage?, McpWindow.manage?(assigns.state.current_user))

    ~H"""
    <div
      id={@id}
      class={[
        "grid items-center gap-3 border-b border-[#f4f3ef] px-5 py-3 max-[980px]:grid-cols-2 max-[980px]:gap-y-2",
        @grid,
        @new? && "mk-in"
      ]}
      data-testid="hub-mcp-row"
      data-key={@record.key}
      data-state={(@archived? && "archived") || McpWindow.state(@closed?, @paused?)}
    >
      <.link navigate={@page} class="min-w-0 no-underline max-[980px]:col-span-2">
        <span
          class="block truncate text-[13px] font-bold text-[#17161a]"
          title={@record.name}
          data-testid="hub-mcp-name"
        >
          {@record.name}
        </span>
        <span
          :if={@record.summary}
          class="block truncate text-[11.5px] font-medium text-[#6f6d68]"
          title={@record.summary}
        >
          {@record.summary}
        </span>
        <Components.site_label :if={@site} name={@site} testid="hub-mcp-site" />
      </.link>
      <span class="flex min-w-0 items-center gap-1.5">
        <span
          class={[
            Components.mono_font(),
            "min-w-0 text-[11.5px] text-[#3a382f] [overflow-wrap:anywhere]"
          ]}
          data-testid="hub-mcp-address"
        >
          {@path}
        </span>
        <button
          type="button"
          phx-click={LivePage.copy(@path)}
          aria-label={gettext("Copy the address")}
          class="mk-b2 inline-flex size-6 flex-none cursor-pointer items-center justify-center rounded-[7px] border border-[#ecebe6] bg-white text-[#5c5a54]"
          data-testid="hub-mcp-copy"
        >
          <Components.glyph name="copy" size={11} />
        </button>
      </span>
      <span
        class={[
          Components.space_font(),
          "text-right text-[14px] font-semibold text-[#17161a] max-[980px]:text-left"
        ]}
        data-testid="hub-mcp-tools"
        data-count={@reach.tools}
        data-mode={@reach.mode}
      >
        {Localized.number(@reach.tools)}
        <span
          class="block text-[10.5px] font-bold text-[#6f6d68]"
          data-testid="hub-mcp-mode"
        >
          {MishkaAutomationWeb.Hub.Sections.mode_text(@reach.mode)}
        </span>
      </span>
      <span>
        <span
          class={[
            "inline-flex rounded-[7px] px-2 py-0.5 text-[11px] font-bold whitespace-nowrap",
            access_class(@record.access)
          ]}
          data-testid="hub-mcp-access"
        >
          {@access}
        </span>
      </span>
      <span
        class="text-right text-[13px] font-semibold text-[#17161a] max-[980px]:text-left"
        data-testid="hub-mcp-keys"
      >
        {keys_text(@numbers)}
      </span>
      <span
        class={[Components.mono_font(), "text-right text-[12px] text-[#3a382f] max-[980px]:text-left"]}
        data-testid="hub-mcp-calls"
      >
        {(@numbers && Localized.number(@numbers.calls)) || "—"}
      </span>
      <span>
        <span
          class={[
            "inline-flex items-center gap-1.5 rounded-full px-2 py-0.5 text-[11px] font-bold whitespace-nowrap",
            (@paused? || @closed?) && "bg-[#f2f1ec] text-[#5c5a54]",
            !(@paused? || @closed?) && "bg-[#edf7f1] text-[#177a53]"
          ]}
          title={
            @closed? &&
              gettext(
                "A master closed this site to MCPs without sign-in. It works again once a master opens the site."
              )
          }
          data-testid="hub-mcp-state"
        >
          <span class={[
            "h-1.5 w-1.5 rounded-full",
            ((@paused? || @closed?) && "bg-[#cfcdc6]") || "bg-[#2fa36b]"
          ]}></span>
          {(@archived? && gettext("Archived")) ||
            McpWindow.state_text(McpWindow.state(@closed?, @paused?))}
        </span>
      </span>
      <span class="flex items-center justify-end gap-1.5 max-[980px]:col-span-2 max-[980px]:justify-start">
        <.link
          :if={!@archived?}
          navigate={@page}
          class={@square}
          title={gettext("Open")}
          aria-label={gettext("Open \"{$name}\"", name: @record.name)}
          data-testid="hub-mcp-open"
        >
          <Components.glyph name="ext" size={14} />
        </.link>
        <button
          :if={@manage? and !@archived? and !@paused? and !@closed?}
          type="button"
          phx-click="hub_mcp_pause"
          phx-value-id={@record.id}
          class={@square}
          title={gettext("Pause")}
          aria-label={gettext("Pause \"{$name}\"", name: @record.name)}
          data-testid="hub-mcp-pause"
        >
          <Components.glyph name="pause" size={14} />
        </button>
        <button
          :if={@manage? and !@archived? and @paused? and !@closed?}
          type="button"
          phx-click="hub_mcp_resume"
          phx-value-id={@record.id}
          class={@square}
          title={gettext("Resume")}
          aria-label={gettext("Resume \"{$name}\"", name: @record.name)}
          data-testid="hub-mcp-resume"
        >
          <Components.glyph name="play" size={14} />
        </button>
        <button
          :if={@manage? and @archived?}
          type="button"
          phx-click="hub_mcp_restore"
          phx-value-id={@record.id}
          class={@square}
          title={gettext("Restore")}
          aria-label={gettext("Restore \"{$name}\"", name: @record.name)}
          data-testid="hub-mcp-restore"
        >
          <Components.glyph name="undo" size={14} />
        </button>
        <button
          :if={@manage? and @archived?}
          type="button"
          phx-click="hub_mcp_ask_permanent_destroy"
          phx-value-id={@record.id}
          class={@square_danger}
          title={gettext("Delete permanently")}
          aria-label={gettext("Delete \"{$name}\" permanently", name: @record.name)}
          data-testid="hub-mcp-permanent-destroy"
        >
          <Components.glyph name="trash" size={14} />
        </button>
        <button
          :if={@manage? and !@archived?}
          type="button"
          phx-click="hub_mcp_ask_remove"
          phx-value-id={@record.id}
          class={@square_danger}
          title={gettext("Archive")}
          aria-label={gettext("Archive \"{$name}\"", name: @record.name)}
          data-testid="hub-mcp-remove"
        >
          <Components.glyph name="trash" size={14} />
        </button>
      </span>
    </div>
    """
  end

  defp numbers(%{numbers: %{keys: _} = numbers}), do: numbers
  defp numbers(_mcp), do: nil

  defp listed(%{listed: count}) when is_integer(count), do: count
  defp listed(_mcp), do: nil

  defp keys_text(%{keys: 0}), do: gettext("none")
  defp keys_text(%{keys: keys}), do: Localized.number(keys)
  defp keys_text(_unread), do: "—"

  defp access_class(:people), do: "bg-[#f2f1fc] text-[#4f4bcc]"
  defp access_class(:everyone), do: "bg-[#edf7f1] text-[#177a53]"
  defp access_class(:open), do: "bg-[#fdf3dc] text-[#8a5a00]"
  defp access_class(_staff), do: "bg-[#f2f1ec] text-[#5c5a54]"

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-2" data-testid="hub-mcp-skeleton">
      <span :for={_ <- 1..2} class="mk-skel h-[50px] rounded-xl"></span>
    </div>
    """
  end
end
