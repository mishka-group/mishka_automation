# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.McpUsers do
  @moduledoc """
  One MCP's People tab when it has no list of its own (a built-in MCP, or one for staff or
  everyone; #188, design board MCP, "Who uses it"): the people who have a live key or sign-in on
  its address now, each with how many and when one was last used
  (`MishkaAutomation.Hub.Page.McpPage.users/1`, one read after the tab opens).

  A master on All sites reads the people of every site, each with their site, twenty at a time
  (`MishkaAutomation.Hub.Page.McpPage.users_everywhere/4`), and a Site filter keeps them to one.

  ## Test ids

  `hub-mcp-users`, `hub-mcp-user` (with `data-user`, `data-keys`), `hub-mcp-user-site`,
  `hub-mcp-users-site`, `hub-mcp-users-more`, `hub-mcp-users-none`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Page.McpPage
  alias MishkaAutomation.People
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Control.SitePick
  alias MishkaAutomationWeb.Hub.McpTabs
  alias MishkaAutomationWeb.Pickers
  alias MishkaAutomationWeb.Settings.ConnectionCells
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Localized

  @per 20

  @impl true
  def mount(socket), do: {:ok, assign(socket, shown: @per, of_site: nil)}

  @impl true
  def update(%{site_picked: site_id}, socket) do
    new_socket =
      socket
      |> assign(shown: @per, of_site: if(site_id != AdminSite.all(), do: site_id))
      |> read_users()

    {:ok, new_socket}
  end

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(id: assigns.id, record: assigns.record, viewer: assigns.context[:actor])
      |> read_users()

    {:ok, new_socket}
  end

  defp read_users(%{assigns: %{record: %{site_id: nil} = view, viewer: %{site_id: nil}}} = socket) do
    %{viewer: master, shown: shown, of_site: site_id} = socket.assigns

    MishkaGervaz.Messages.assign_async(socket, :users, fn ->
      found = McpPage.users_everywhere(view, master, shown, site_id)
      {:ok, %{users: %{found | users: named(found.users, master)}}}
    end)
  end

  defp read_users(%{assigns: %{record: view, viewer: viewer}} = socket) do
    MishkaGervaz.Messages.assign_async(socket, :users, fn ->
      {:ok, %{users: %{users: view |> McpPage.users() |> named(viewer), more?: false}}}
    end)
  end

  # Each person by name, as in the pickers, and their address as the MCP's own people list writes
  # it: this page is of who manages the MCP's people.
  defp named(rows, viewer) do
    names = rows |> Enum.map(& &1.user) |> Pickers.names_for(viewer)

    Enum.map(rows, fn row ->
      address = People.shown_address(row.user, viewer)
      Map.merge(row, %{name: names[row.user.id], address: address})
    end)
  end

  @impl true
  def handle_event("more", _params, socket) do
    new_socket =
      socket
      |> update(:shown, &(&1 + @per))
      |> read_users()

    {:noreply, new_socket}
  end

  @impl true
  def render(assigns) do
    found = assigns.users.result || %{users: [], more?: false}

    assigns =
      assign(assigns,
        rows: found.users,
        more?: found.more?,
        every_site?: is_nil(assigns.record.site_id),
        picks?: is_nil(assigns.record.site_id) and match?(%{site_id: nil}, assigns.viewer)
      )

    ~H"""
    <section class={McpTabs.card()} data-testid="hub-mcp-users">
      <McpTabs.card_head
        title={gettext("Who uses it")}
        sub={gettext("The people who have a key or a sign-in on this address now.")}
      >
        <.live_component
          :if={@picks?}
          module={SitePick}
          id="hub-mcp-users-site"
          current_user={@viewer}
          chosen={@of_site || AdminSite.all()}
          told={{__MODULE__, @id}}
          testid="hub-mcp-users-site"
        />
      </McpTabs.card_head>
      <div class="grid grid-cols-[minmax(0,2fr)_140px_140px] gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2 text-[10.5px] font-bold uppercase tracking-[0.08em] text-[#8a877f] max-[640px]:hidden">
        <span>{gettext("Person")}</span>
        <span>{gettext("Keys and sign-ins")}</span>
        <span>{gettext("Last used")}</span>
      </div>
      <div :if={!@users.ok?} class="mk-late flex flex-col gap-2 px-5 py-3">
        <span :for={_ <- 1..2} class="mk-skel h-[42px] rounded-xl"></span>
      </div>
      <div
        :for={row <- @rows}
        class="grid grid-cols-[minmax(0,2fr)_140px_140px] items-center gap-3 border-b border-[#f4f3ef] px-5 py-2.5 max-[640px]:grid-cols-2"
        data-testid="hub-mcp-user"
        data-user={row.user.id}
        data-keys={row.keys}
      >
        <span class="min-w-0 max-[640px]:col-span-2">
          <span class="block truncate text-[13px] font-bold text-[#17161a]">
            {row.name}
          </span>
          <span
            :if={row.address}
            class="block truncate text-[11.5px] font-medium text-[#6f6d68]"
          >
            {row.address}
          </span>
          <Components.site_label
            :if={@every_site?}
            name={row.site.name}
            testid="hub-mcp-user-site"
          />
        </span>
        <span class="text-[13px] font-semibold text-[#17161a]">{Localized.number(row.keys)}</span>
        <span class="text-xs font-medium text-[#3a382f]">
          {(row.last_used_at && ConnectionCells.last_used_text(row.last_used_at)) ||
            gettext("never")}
        </span>
      </div>
      <div
        :if={@users.ok? and @rows == []}
        class="mx-5 my-4 rounded-xl border border-dashed border-[#e1dfd8] px-4 py-5 text-center text-xs font-medium text-[#6f6d68]"
        data-testid="hub-mcp-users-none"
      >
        {gettext("Nobody has a key or a sign-in on it yet.")}
      </div>
      <div :if={@more?} class="flex justify-center px-5 pt-3">
        <button
          type="button"
          phx-click="more"
          phx-target={@myself}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
          data-testid="hub-mcp-users-more"
        >
          {gettext("Show more people")}
        </button>
      </div>
      <div class="px-5 py-[11px] text-[11.5px] font-medium text-[#6f6d68]">
        {(@record.built_in? &&
            gettext("Built in: who may use it comes from the permissions of each person.")) ||
          gettext("Who may use it comes from its setting and each person's permissions.")}
      </div>
    </section>
    """
  end
end
