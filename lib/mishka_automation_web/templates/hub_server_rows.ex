# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.HubServerRows do
  @moduledoc """
  The rows of the MCP hub page's Outside servers (#183), the template of
  `MishkaAutomation.HubServer`'s `:hub_servers` table: one row a server, the newest first, in the
  columns of the inside servers above it (`MishkaAutomationWeb.Hub.ServerCells.row/1`): its name
  and address, kind, how callers sign in, its tool count, the calls of its last 24 hours as bars
  and its usual wait (`calls_numbers`), and its health (green healthy, amber slow, rose
  unreachable with Try again, grey paused, indigo while its tools are read); for a master on All
  sites also its site. Pressing a name opens One server (#66).

  ## Test ids

  `hub-outside-row` (with `data-health`), `hub-server-skeleton`, `hub-server-empty`, and in each
  row the ids of `MishkaAutomationWeb.Hub.ServerCells`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.{Components, PageFilters, Routes}
  alias MishkaAutomationWeb.Hub.ServerCells
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCore.Runtime.Idna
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
      <PageFilters.site
        table={%{state: @state, static: @static, myself: @myself}}
        class={["mx-5 mt-3", PageFilters.beside()]}
        testid="hub-server-site-filter"
      />
      <div
        :if={@loading?}
        class="mk-late flex flex-col gap-2 px-5 py-3"
        data-testid="hub-server-skeleton"
      >
        <span :for={_ <- 1..2} class="mk-skel h-[50px] rounded-xl"></span>
      </div>

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={[@loading? && "mk-stale"]}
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
        class="mx-5 my-4 rounded-xl border border-dashed border-[#e1dfd8] px-4 py-6 text-center"
        data-testid="hub-server-empty"
      >
        <div class={["text-[14px] font-semibold text-[#17161a]", Components.space_font()]}>
          {(Helpers.filter_value(@state, :site) && gettext("No outside server on this site")) ||
            gettext("No outside server yet")}
        </div>
        <div class="mt-1 text-xs font-medium text-[#6f6d68]">
          {gettext("Add a server to give agents and workflows its tools, behind this hub's rules.")}
        </div>
      </div>

      <div :if={@state.has_more?} class="flex justify-center py-3">
        <Helpers.load_more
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
      |> assign(:site, MishkaAutomationWeb.Helpers.row_site(server, assigns.state))
      |> assign(:numbers, numbers(server))
      |> assign(:retry, server.health == :unreachable && server.id)

    ~H"""
    <ServerCells.row
      id={@id}
      testid="hub-outside-row"
      server={@record.name}
      navigate={Routes.hub_server_path(@record.id)}
      name={@record.name}
      address={Idna.display(@record.url)}
      kind={ServerCells.kind_text(@record.kind)}
      auth={ServerCells.auth_text(@record.auth)}
      tools={length(@record.tools || [])}
      numbers={@numbers}
      health={ServerCells.shown_health(@record)}
      health_text={ServerCells.shown_health_text(@record)}
      site={@site}
      retry={@retry}
      new?={@new?}
    />
    """
  end

  defp numbers(%{calls_numbers: %{bars: _bars} = numbers}), do: numbers
  defp numbers(_server), do: nil

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-2" data-testid="hub-server-skeleton">
      <span :for={_ <- 1..2} class="mk-skel h-[50px] rounded-xl"></span>
    </div>
    """
  end
end
