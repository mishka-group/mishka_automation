# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Clients do
  @moduledoc """
  Every client of the MCP hub, at `/admin/dashboard/automation/hub/clients?state=&q=`: the page the
  hub's Clients card links to ("See all N clients"), reached from there and from the way back
  "MCP hub" in its head; it has no menu entry of its own.

  The list is `MishkaAutomation.HubClient`'s gervaz table
  (`MishkaAutomation.Resources.Fragments.HubClientAdmin`) in the hub's rows
  (`MishkaAutomationWeb.Templates.HubClientRows`): one soft card a client, read a page at a time,
  streamed, and live through the table's own realtime. Each row opens One client.

  The page owns its address (`MishkaCmsCoreWeb.Live.Admin.UrlNames`): `state` is one of the chips
  (`connected`, `active`, `revoked`; none is All) and `q` the words of the search box, which find a
  client by its name or the person it acts as. A value that is no text (`?q[a]=b`) is read as not
  given. The chips draw the table's own counts of its State
  filter, counted under the search, so each says how many rows pressing it shows.

  A site admin sees their site's clients, and a person who holds only the keys area their own; a
  master the site picked, or on All sites every site's, each row with its site.

  Live: a call through the hub (`MishkaAutomation.Topics.hub/1`) reads the table again, once for a
  burst, for the calls each row counts today. The Live button of the head holds the changes.

  ## Test ids

  `automation-hub-clients-page`, `hub-clients-state` (with `hub-clients-state-<all|connected|active|revoked>`),
  `hub-clients-filters-form`; the rows' own in `MishkaAutomationWeb.Templates.HubClientRows`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.hub.clients")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{HubClient, Topics}
  alias MishkaAutomationWeb.{Components, PageFilters, Routes}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, UrlNames}

  @table "hub-clients-table"
  @params ~w(state site q)
  @states ~w(connected active revoked)
  @names [prefix: "hc", filters: [:q, :site, :state]]
  @card "rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(page_title: gettext("Clients of the MCP hub"), params: %{}, url_state: nil)
      |> MishkaAutomationWeb.Live.tables(&Topics.hub/1, &read_again/1, halt: false)

    {:ok, new_socket}
  end

  @impl true
  def handle_params(params, uri, socket) do
    own = Helpers.address(params, @params, ["site"])
    url_state = UrlNames.decode(own, uri, HubClient, @names)

    {:noreply, assign(socket, params: own, url_state: url_state)}
  end

  ## Presses

  @impl true
  def handle_event("hub_clients_state", %{"state" => state}, socket),
    do: {:noreply, patch(socket, %{"state" => chip(state)})}

  def handle_event("filter", params, socket),
    do: {:noreply, patch(socket, PageFilters.changes(params, ["q"]))}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp chip(state) when state in @states, do: state
  defp chip(_all), do: nil

  defp patch(socket, changes) do
    params = Map.merge(socket.assigns.params, changes)
    query = params |> Enum.reject(fn {_name, value} -> value in [nil, ""] end) |> Enum.sort()
    push_patch(socket, to: Routes.hub_clients_path(query))
  end

  ## What the page hears

  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:hub_call" <> _rest} = message,
        socket
      ),
      do: {:noreply, LivePage.heard_row(socket, message, %{}, &read_again/1)}

  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &Function.identity/1)}

  def handle_info({:page_filter, "site", value}, socket),
    do: {:noreply, patch(socket, %{"site" => value})}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp read_again(socket) do
    send_update(MishkaGervaz.Table.Web.Live, id: @table, gervaz_refresh: true)
    socket
  end

  ## Drawing

  @doc false
  def options(table) do
    counts = Map.get(table.state.filter_counts || %{}, :state, %{})

    [
      {"all", gettext("All"), ""},
      {"connected", gettext("Connected now"), "connected"},
      {"active", gettext("Active"), "active"},
      {"revoked", gettext("Revoked"), "revoked"}
    ]
    |> Enum.map(fn {value, label, key} ->
      %{value: value, label: label, count: counts[key]}
    end)
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, card: @card, table: @table)

    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-hub-clients-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <Components.page_head
        live_held={@live_held}
        title={gettext("Clients")}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Library"), navigate: Routes.library_path()},
          %{label: gettext("MCP hub"), navigate: Routes.hub_path()},
          %{label: gettext("Clients")}
        ]}
      >
        <:sub>
          {gettext(
            "Every key and agent that uses the hub, each acting as a person with at most that person's permissions. Press one to open it."
          )}
        </:sub>
      </Components.page_head>

      <section class={@card} aria-label={gettext("Clients")} data-testid="hub-clients-list">
        <.live_component
          :if={@url_state}
          module={MishkaGervaz.Table.Web.Live}
          id={@table}
          resource={MishkaAutomation.HubClient}
          current_user={@current_user}
          url_state={@url_state}
        >
          <:filter_actions :let={table}>
            <div class="mb-3 flex flex-wrap items-end justify-between gap-3">
              <Components.segmented
                options={options(table)}
                value={@params["state"] || "all"}
                event="hub_clients_state"
                param="state"
                label={gettext("Which clients")}
                testid="hub-clients-state"
              />
              <PageFilters.form id="hub-clients-filters-form">
                <PageFilters.site table={table} testid="hub-clients-filter-site" />
                <PageFilters.filter table={table} name={:q} testid="hub-clients-filter-q" />
              </PageFilters.form>
            </div>
          </:filter_actions>
        </.live_component>
      </section>
    </div>
    """
  end
end
