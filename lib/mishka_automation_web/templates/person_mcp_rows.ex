# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.PersonMcpRows do
  @moduledoc """
  The rows of "MCPs they may use" on One person's Agent access (owner item 5), the template the
  person page mounts `MishkaAutomation.HubMcp`'s `:hub_mcps` table with (view `:person`, the
  hidden `person` filter): one row an MCP made on the site that the person may use, or whose
  list waits for them, by name, each from its `person_on`
  (`MishkaAutomation.Resources.Calculations.HubMcpPersonOn`).

  Each row has its name (to its page) and site for a master, how they may use it (Listed, Staff,
  Everyone, Master) with why it waits when it does (the key form's sentence,
  `MishkaAutomation.Resources.Validations.HubGroup.refused/3`), Paused when it is, their live
  keys, agents and calls today, when one was last used, and its buttons
  (`MishkaAutomationWeb.Hub.PersonAccess.row_actions/1`). Below 640px a row folds to two lines.

  ## Test ids

  `person-mcp-table`, `person-mcp-row` (with `data-key`, `data-how` and `data-waits`),
  `person-mcp-name`, `person-mcp-how`, `person-mcp-waits`, `person-mcp-paused`,
  `person-mcp-keys`, `person-mcp-agents`, `person-mcp-calls`, `person-mcp-last-used`,
  `person-mcp-empty`, `person-mcp-skeleton`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Resources.Validations.HubGroup
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Hub.PersonAccess
  alias MishkaAutomationWeb.Settings.ConnectionCells
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @grid "grid-cols-[minmax(0,1.6fr)_minmax(110px,1fr)_52px_56px_80px_96px_minmax(96px,auto)]"

  @impl true
  def name, do: :person_mcp_rows

  @impl true
  def label, do: gettext("MCPs they may use")

  @impl true
  def icon, do: "grid"

  @impl true
  def description, do: gettext("One row an MCP one person may use")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:grid, @grid)

    ~H"""
    <div id={@static.id} data-testid="person-mcp-table">
      <div class={[
        "grid gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2 text-[10.5px] font-bold whitespace-nowrap uppercase tracking-[0.08em] text-[#8a877f] max-[1180px]:hidden",
        @grid
      ]}>
        <span>{gettext("MCP")}</span>
        <span>{gettext("How")}</span>
        <span class="text-right">{gettext("Keys")}</span>
        <span class="text-right">{gettext("Agents")}</span>
        <span class="text-right" title={gettext("Calls since midnight, on the site's clock")}>
          {gettext("Calls today")}
        </span>
        <span>{gettext("Last used")}</span>
        <span class="sr-only">{gettext("Actions")}</span>
      </div>

      <div
        :if={@loading?}
        class="mk-late flex flex-col gap-2 px-5 py-3"
        data-testid="person-mcp-skeleton"
      >
        <span :for={_ <- 1..2} class="mk-skel h-[46px] rounded-xl"></span>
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
        class="mx-5 my-4 rounded-xl border border-dashed border-[#e1dfd8] px-4 py-5 text-center text-xs font-medium text-[#6f6d68]"
        data-testid="person-mcp-empty"
      >
        {gettext("No MCP made on this site is theirs yet. Add them to one, or make one for them.")}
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
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    mcp = assigns.record
    on = mcp.person_on

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:on, on)
      |> assign(:new?, TableTemplate.just_arrived?(mcp))
      |> assign(:site, MishkaAutomationWeb.Helpers.row_site(mcp, assigns.state))
      |> assign(:paused?, not is_nil(mcp.paused_at))
      |> assign(:page, Routes.hub_mcp_path(mcp.key, site: mcp.site_id))
      |> assign(:waits, on.refusal && HubGroup.refused(on.refusal, on.who, mcp.name))

    ~H"""
    <div
      id={@id}
      class={[
        "grid items-center gap-3 border-b border-[#f4f3ef] px-5 py-3 max-[1180px]:grid-cols-4 max-[1180px]:gap-y-1.5 max-[640px]:grid-cols-2",
        @grid,
        @new? && "mk-in"
      ]}
      data-testid="person-mcp-row"
      data-key={@record.key}
      data-how={@on.how}
      data-waits={to_string(not is_nil(@waits))}
    >
      <.link navigate={@page} class="min-w-0 no-underline max-[1180px]:col-span-2">
        <span
          class="block truncate text-[13px] font-bold text-[#17161a]"
          title={@record.name}
          data-testid="person-mcp-name"
        >
          {@record.name}
          <span
            :if={@paused?}
            class="ml-1.5 rounded-[6px] bg-[#f2f1ec] px-1.5 py-0.5 text-[10.5px] font-bold text-[#5c5a54]"
            data-testid="person-mcp-paused"
          >
            {gettext("Paused")}
          </span>
        </span>
        <span
          :if={@record.summary}
          class="block truncate text-[11.5px] font-medium text-[#6f6d68]"
          title={@record.summary}
        >
          {@record.summary}
        </span>
        <Components.site_label :if={@site} name={@site} testid="person-mcp-site" />
      </.link>
      <span class="min-w-0 max-[1180px]:col-span-2">
        <span
          class={[
            "inline-flex rounded-[7px] px-2 py-0.5 text-[11px] font-bold whitespace-nowrap",
            how_class(@on.how, @waits)
          ]}
          data-testid="person-mcp-how"
        >
          {how_text(@on.how, @waits)}
        </span>
        <span
          :if={@waits}
          class="mt-1 block text-[11px] font-medium text-[#8a5a00]"
          data-testid="person-mcp-waits"
        >
          {@waits}
        </span>
      </span>
      <span
        class="text-right text-[13px] font-semibold text-[#17161a] max-[1180px]:text-left"
        data-testid="person-mcp-keys"
      >
        <span class="hidden text-[11px] font-medium text-[#6f6d68] max-[1180px]:inline">
          {gettext("Keys")}
        </span>
        {Localized.number(@on.keys)}
      </span>
      <span
        class="text-right text-[13px] font-semibold text-[#17161a] max-[1180px]:text-left"
        data-testid="person-mcp-agents"
      >
        <span class="hidden text-[11px] font-medium text-[#6f6d68] max-[1180px]:inline">
          {gettext("Agents")}
        </span>
        {Localized.number(@on.agents)}
      </span>
      <span
        class="text-right text-[13px] font-semibold text-[#17161a] max-[1180px]:text-left"
        data-testid="person-mcp-calls"
      >
        <span class="hidden text-[11px] font-medium text-[#6f6d68] max-[1180px]:inline">
          {gettext("Calls today")}
        </span>
        {Localized.number(@on.calls)}
      </span>
      <span class="text-xs font-medium text-[#3a382f]" data-testid="person-mcp-last-used">
        {(@on.last_used_at && ConnectionCells.last_used_text(@on.last_used_at)) ||
          gettext("never")}
      </span>
      <span class="flex justify-end gap-1.5 max-[1180px]:col-span-full max-[1180px]:justify-start">
        <PersonAccess.row_actions mcp={@record} on={@on} state={@state} />
      </span>
    </div>
    """
  end

  defp how_text(_how, waits) when is_binary(waits), do: gettext("Listed, waits")
  defp how_text(:listed, _waits), do: gettext("Listed")
  defp how_text(:staff, _waits), do: gettext("Staff")
  defp how_text(:everyone, _waits), do: gettext("Everyone")
  defp how_text(:master, _waits), do: gettext("A master")
  defp how_text(_how, _waits), do: gettext("Through their permissions")

  defp how_class(_how, waits) when is_binary(waits), do: "bg-[#fdf3dc] text-[#8a5a00]"
  defp how_class(:listed, _waits), do: "bg-[#f2f1fc] text-[#4f4bcc]"
  defp how_class(:everyone, _waits), do: "bg-[#edf7f1] text-[#177a53]"
  defp how_class(_staff, _waits), do: "bg-[#f2f1ec] text-[#5c5a54]"

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-2 px-5 py-3" data-testid="person-mcp-skeleton">
      <span :for={_ <- 1..2} class="mk-skel h-[46px] rounded-xl"></span>
    </div>
    """
  end
end
