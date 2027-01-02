# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.SitePick do
  @moduledoc """
  A page's site pick, for a master: the live map's, and with `told` the Site filter of a page that is
  more than one table (Knowledge). It is gervaz's combobox (`search_select/1` of
  `MishkaAutomationWeb.UIAdapter`, the piece the log's site filter is drawn with), so a master with
  many sites searches them as they type and reads them a page at a time, instead of one long
  select.

  The list opens with "All N sites" (`MishkaAutomationWeb.Control.Page.all_sites/0`) and the first
  page of active sites by name; "Load more" adds the next page, and a search lists the sites whose
  name or host holds what was typed, a page at a time. The sites are read from the core's memory
  (`MishkaCmsCore.Layouts.SiteSwitcher.page/5`, the admin top bar's switcher), so opening,
  searching and paging run no query.

  A pick is the master's site for every admin page, as the top bar's switcher keeps it
  (`MishkaCmsCore.Accounts.AdminSite.keep/2`): the page opens again on the Control room for that
  site, or for every site on "All sites". A pick `AdminSite` refuses (a site admin, a site that is
  gone) changes nothing.

  With `told` the pick keeps nothing: the LiveView is sent `{:site_picked, site_id}`, nil for every
  site, and narrows what it shows. `testid` names the pick on that page. A window that needs one site, such
  as a tool's Try it, hands its own component as `told: {module, id}`, which is sent the pick as its
  `site_picked`, and `every_site: false`, which leaves "All sites" out.

  The combobox's pushes (`relation_focus`, `relation_search`, `relation_load_more`,
  `relation_select`, `relation_close_dropdown`) come here.

      <.live_component module={SitePick} id="control-pick-site" current_user={@current_user}
        chosen={(@all_sites && "all") || @current_user.site_id} />
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Control.Page
  alias MishkaAutomationWeb.{Routes, UIAdapter}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Layouts.SiteSwitcher
  alias MishkaCmsCore.Runtime.States.SiteState

  @field "mk-field h-[30px] w-full rounded-[9px] border border-[#ecebe6] bg-white px-2 " <>
           "text-[11.5px] font-bold text-[#3a382f] outline-none"

  @doc "How many sites a page of the pick holds: the top bar switcher's page."
  @spec per_page() :: pos_integer()
  def per_page, do: SiteSwitcher.per_page()

  @impl true
  def mount(socket) do
    new_socket =
      socket
      |> assign(open?: false, search: "", options: [], more?: false, loaded: 0)
      |> assign(told: false, every_site: true, testid: "control-pick-site")

    {:ok, new_socket}
  end

  @impl true
  def update(assigns, socket), do: {:ok, assign(socket, assigns)}

  @impl true
  def handle_event("relation_focus", _params, socket) do
    new_socket =
      case socket.assigns.open? do
        true -> socket
        false -> socket |> assign(:open?, true) |> load(socket.assigns.search, 0)
      end

    {:noreply, new_socket}
  end

  def handle_event("relation_search", params, socket) do
    term = String.trim(params["value"] || "")

    new_socket =
      case term == socket.assigns.search and socket.assigns.open? do
        true -> socket
        false -> socket |> assign(:open?, true) |> load(term, 0)
      end

    {:noreply, new_socket}
  end

  def handle_event("relation_load_more", _params, socket) do
    new_socket = load(socket, socket.assigns.search, socket.assigns.loaded)
    {:noreply, new_socket}
  end

  def handle_event("relation_select", %{"id" => chosen}, %{assigns: %{chosen: chosen}} = socket),
    do: {:noreply, closed(socket)}

  def handle_event("relation_select", %{"id" => site}, %{assigns: %{told: true}} = socket)
      when is_binary(site) do
    send(self(), {:site_picked, if(site != AdminSite.all(), do: site)})
    {:noreply, closed(socket)}
  end

  def handle_event("relation_select", %{"id" => site}, %{assigns: %{told: {module, id}}} = socket)
      when is_binary(site) do
    with {:ok, _site} <- SiteState.get(site), do: send_update(module, id: id, site_picked: site)
    {:noreply, closed(socket)}
  end

  def handle_event("relation_select", %{"id" => site}, socket) when is_binary(site) do
    new_socket =
      case AdminSite.keep(socket.assigns.current_user, site) do
        :ok -> push_navigate(socket, to: Routes.control_path(), replace: true)
        _refused -> closed(socket)
      end

    {:noreply, new_socket}
  end

  def handle_event("relation_close_dropdown", _params, socket),
    do: {:noreply, closed(socket)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp closed(socket), do: assign(socket, open?: false, search: "", options: [], loaded: 0)

  defp load(socket, term, offset) do
    %{current_user: user} = socket.assigns
    ids = SiteSwitcher.search_ids(term, user, Routes.control_path())
    page = SiteSwitcher.page(term, nil, offset, per_page(), ids)
    found = Enum.map(page.sites, &{&1.name, &1.id})

    options =
      case {offset, term} do
        {0, ""} -> if socket.assigns.every_site, do: [all() | found], else: found
        {0, _typed} -> found
        _next -> socket.assigns.options ++ found
      end

    assign(socket,
      search: term,
      options: options,
      more?: page.more?,
      loaded: offset + length(page.sites)
    )
  end

  defp all, do: {Page.all_sites(), AdminSite.all()}

  defp picked(nil), do: []
  defp picked("all"), do: [all()]

  defp picked(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} -> [{name, site_id}]
      _gone -> []
    end
  end

  @impl true
  def render(assigns) do
    picker = %{
      __changed__: nil,
      id: assigns.id <> "-input",
      name: "site",
      filter_name: "site",
      table_id: assigns.id,
      myself: assigns.myself,
      options: assigns.options,
      value: assigns.chosen,
      selected_options: picked(assigns.chosen),
      placeholder: if(assigns.every_site, do: Page.all_sites(), else: gettext("Pick a site")),
      search: true,
      class: @field,
      has_more?: assigns.more?,
      loading?: false,
      dropdown_open?: assigns.open?,
      search_term: assigns.search,
      empty_text: gettext("No site matches"),
      min_chars: 1,
      debounce: 300
    }

    assigns = assign(assigns, :picker, picker)

    ~H"""
    <div
      id={@id}
      class="w-[190px] max-[640px]:w-full"
      aria-label={gettext("Site")}
      data-testid={@testid}
    >
      {UIAdapter.search_select(@picker)}
    </div>
    """
  end
end
