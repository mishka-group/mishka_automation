# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.HubServerRows do
  @moduledoc """
  The rows of the MCP hub page's Outside servers (#183), the template of
  `MishkaAutomation.HubServer`'s `:hub_servers` table: one soft card a server, the newest first,
  with its health dot (green healthy, amber slow or reading, rose unreachable, grey paused), its
  name and address, how callers sign in, its tool count and, for a master on All sites, its site.
  Pressing a card opens One server (#66).

  ## Test ids

  `hub-outside-row` (with `data-health`), `hub-server-skeleton`, `hub-server-empty`, and in each
  row `hub-server-name`, `hub-server-url`, `hub-server-auth`, `hub-server-tools`,
  `hub-server-site`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Hub.ServerCells
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @impl true
  def name, do: :hub_server_rows

  @impl true
  def label, do: gettext("Outside servers")

  @impl true
  def icon, do: "hero-server"

  @impl true
  def description, do: gettext("One card an outside server of the MCP hub")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type != :more)

    ~H"""
    <div id={@static.id} data-testid="hub-server-table">
      <div :if={@loading?} class="mk-late flex flex-col gap-2" data-testid="hub-server-skeleton">
        <span :for={_ <- 1..2} class="mk-skel h-[50px] rounded-xl"></span>
      </div>

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col gap-2", @loading? && "mk-stale"]}
        data-testid="hub-server-rows"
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
        class="rounded-xl border border-dashed border-[#e1dfd8] px-4 py-6 text-center"
        data-testid="hub-server-empty"
      >
        <div class={["text-[14px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("No outside server yet")}
        </div>
        <div class="mt-1 text-xs font-medium text-[#6f6d68]">
          {gettext("Add a server to give agents and workflows its tools, behind this hub's rules.")}
        </div>
      </div>

      <div :if={@state.has_more?} class="flex justify-center pt-3">
        <Shared.render_load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show more servers")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    server = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(server))
      |> assign(:site, MishkaAutomationWeb.Helpers.site_name(server))

    ~H"""
    <.link
      id={@id}
      navigate={Routes.hub_server_path(@record.id)}
      role="row"
      data-testid="hub-outside-row"
      data-health={@record.health}
      class={[
        "mk-card flex items-center gap-[11px] rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-[9px] text-inherit no-underline hover:bg-white",
        @new? && "mk-new"
      ]}
    >
      <span class="relative flex h-[30px] w-[30px] flex-none items-center justify-center rounded-[9px] bg-[#eef6f1] text-[#2f7d57]">
        <Components.glyph name="server" size={15} />
        <span
          class={[
            "absolute -right-[3px] -bottom-[3px] box-border h-[9px] w-[9px] rounded-full border-2 border-[#faf9f6]",
            ServerCells.dot(@record.health)
          ]}
          title={ServerCells.health_text(@record.health)}
        ></span>
      </span>
      <span class="min-w-0 flex-auto">
        <span
          class="block truncate text-[12.5px] font-bold text-[#17161a]"
          data-testid="hub-server-name"
        >
          {@record.name}
        </span>
        <span
          class={[Components.mono_font(), "block truncate text-[11px] text-[#6f6d68]"]}
          data-testid="hub-server-url"
        >
          {@record.url}
        </span>
      </span>
      <Components.site_label :if={@site} name={@site} testid="hub-server-site" />
      <span
        class="flex-none rounded-[7px] bg-[#f2f1ec] px-2 py-0.5 text-[11px] font-bold text-[#5c5a54] max-[640px]:hidden"
        data-testid="hub-server-auth"
      >
        {ServerCells.auth_text(@record.auth)}
      </span>
      <span
        class={[
          Components.mono_font(),
          "flex-none whitespace-nowrap text-[11px] text-[#6f6d68] max-[640px]:hidden"
        ]}
        data-testid="hub-server-tools"
      >
        {ServerCells.health_text(@record.health)} · {gettext(
          ".input {$count :number}\n.match $count\none {{1 tool}}\n* {{{$count} tools}}",
          count: length(@record.tools || [])
        )}
      </span>
    </.link>
    """
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-2" data-testid="hub-server-skeleton">
      <span :for={_ <- 1..2} class="mk-skel h-[50px] rounded-xl"></span>
    </div>
    """
  end
end
