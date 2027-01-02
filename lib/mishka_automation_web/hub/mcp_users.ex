# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.McpUsers do
  @moduledoc """
  One MCP's People tab when it has no list of its own (a built-in MCP, or one for staff or
  everyone; #188, design board MCP, "Who uses it"): the people who have a live key or sign-in on
  its address now, each with how many and when one was last used
  (`MishkaAutomation.Hub.Page.McpPage.users/1`, one read after the tab opens).

  ## Test ids

  `hub-mcp-users`, `hub-mcp-user` (with `data-user`, `data-keys`), `hub-mcp-users-none`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Page.McpPage
  alias MishkaAutomation.People
  alias MishkaAutomationWeb.Hub.McpTabs
  alias MishkaAutomationWeb.Pickers
  alias MishkaAutomationWeb.Settings.ConnectionCells
  alias MishkaCmsCore.Localized

  @impl true
  def update(assigns, socket) do
    view = assigns.record

    new_socket =
      socket
      |> assign(record: view)
      |> MishkaGervaz.Messages.assign_async(:users, fn ->
        {:ok, %{users: users(view, assigns.context[:actor])}}
      end)

    {:ok, new_socket}
  end

  # Each person by name, as in the pickers, and their address as the MCP's own people list writes
  # it: this page is of who manages the MCP's people.
  defp users(view, viewer) do
    rows = McpPage.users(view)
    names = rows |> Enum.map(& &1.user) |> Pickers.names_for(viewer)

    Enum.map(rows, fn row ->
      address = People.shown_address(row.user, viewer)
      Map.merge(row, %{name: names[row.user.id], address: address})
    end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section class={McpTabs.card()} data-testid="hub-mcp-users">
      <McpTabs.card_head
        title={gettext("Who uses it")}
        sub={gettext("The people who have a key or a sign-in on this address now.")}
      />
      <div class="grid grid-cols-[minmax(0,2fr)_140px_140px] gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2 text-[10.5px] font-bold uppercase tracking-[0.08em] text-[#8a877f] max-[640px]:hidden">
        <span>{gettext("Person")}</span>
        <span>{gettext("Keys and sign-ins")}</span>
        <span>{gettext("Last used")}</span>
      </div>
      <div :if={!@users.ok?} class="mk-late flex flex-col gap-2 px-5 py-3">
        <span :for={_ <- 1..2} class="mk-skel h-[42px] rounded-xl"></span>
      </div>
      <div
        :for={row <- (@users.ok? && @users.result) || []}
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
        </span>
        <span class="text-[13px] font-semibold text-[#17161a]">{Localized.number(row.keys)}</span>
        <span class="text-xs font-medium text-[#3a382f]">
          {(row.last_used_at && ConnectionCells.last_used_text(row.last_used_at)) ||
            gettext("never")}
        </span>
      </div>
      <div
        :if={@users.ok? and @users.result == []}
        class="mx-5 my-4 rounded-xl border border-dashed border-[#e1dfd8] px-4 py-5 text-center text-xs font-medium text-[#6f6d68]"
        data-testid="hub-mcp-users-none"
      >
        {(is_nil(@record.site_id) && gettext("Pick a site to see its people.")) ||
          gettext("Nobody has a key or a sign-in on it yet.")}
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
