# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ClientTools do
  @moduledoc """
  One client's "What it may call" tab (#67, #182, `automation.hub.client`, key `tools`), three
  parts: the groups of the hub with the one it gets (`MishkaAutomationWeb.Hub.ClientGroups`), the
  tools it called today (`MishkaAutomation.Hub.Page.Facts.tools_called/1`, drawn by
  `MishkaAutomationWeb.Hub.ServerTools` with its own calls and its group's rules), and every tool an
  agent with this key finds at its group's address today, as the hub works it out on each call
  (`MishkaAutomation.Hub.Catalog.for/2` on the caller the door would sign it in as,
  `MishkaAutomation.Hub.Auth.caller_of/1`), searchable by words and ten to a page, each a link to
  the tool's own page.

  The person and their permissions are read once after the tab opens, in one query with no tenant,
  as the sign-in reads them, so a key that acts as a master lists what it calls whether a master or
  the site's admin opens it; the list is the catalogue, which reads none. A client the door would
  refuse (revoked, ended, its person gone from the site or no longer allowed the group) lists
  nothing; a read that fails says so (`hub-client-tools-failed`). The page sends `reread: true`
  when the site's tool settings change (`MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Client`),
  and the three are read again, as on the first open; `reread: :calls` when the hub has a new call,
  and only what it called today is.

  ## Test ids

  `hub-client-tools`, `hub-client-tools-count`, `hub-client-tools-find`, `hub-client-tool`
  (`data-risk`), `hub-client-tools-none`, `hub-client-tools-failed`, `hub-client-tools-pages`, `hub-client-tools-next`,
  `hub-client-tools-prev`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Auth, Catalog}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Hub.{Cells, ClientGroups, ServerTools}
  alias MishkaAutomationWeb.Library.Page

  @per 10
  @groups "hub-client-groups"
  @called "hub-client-called"

  @impl true
  def mount(socket), do: {:ok, assign(socket, q: "", page: 1)}

  @impl true
  def update(%{reread: :calls}, socket) do
    send_update(ServerTools, id: @called, reread: true)
    {:ok, read_called(socket)}
  end

  def update(%{reread: true}, socket) do
    send_update(ClientGroups, id: @groups, reread: true)
    send_update(ServerTools, id: @called, reread: true)

    new_socket =
      socket
      |> read()
      |> read_called()

    {:ok, new_socket}
  end

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :record, :context]))
      |> read_once()

    {:ok, new_socket}
  end

  defp read_once(%{assigns: %{tools: _read}} = socket), do: socket

  defp read_once(socket), do: socket |> read() |> read_called()

  defp read(%{assigns: %{record: client}} = socket),
    do: MishkaGervaz.Messages.assign_async(socket, [:tools, :full?], fn -> tools(client) end)

  defp read_called(%{assigns: %{record: client}} = socket) do
    MishkaGervaz.Messages.assign_async(socket, [:called, :group], fn ->
      with {:ok, tools} <- Facts.tools_called(client),
           do: {:ok, %{called: tools, group: Catalog.group(client.site_id, client.group)}}
    end)
  end

  defp tools(client) do
    case Auth.caller_of(client) do
      {:ok, caller} ->
        tools = Catalog.for(caller, caller.group)

        listed =
          MishkaAutomation.Hub.Protocol.Full.as_listed(caller.tool_group, tools, caller.site_id)

        {:ok, %{tools: tools, full?: listed.mode == :full}}

      {:error, :unauthorized} ->
        {:ok, %{tools: [], full?: false}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @impl true
  def handle_event("find", %{"q" => q}, socket),
    do: {:noreply, assign(socket, q: String.slice(String.trim(q), 0, 120), page: 1)}

  def handle_event("page", %{"page" => page}, socket) do
    case Integer.parse(to_string(page)) do
      {number, ""} -> {:noreply, assign(socket, page: number)}
      _bad -> {:noreply, socket}
    end
  end

  @impl true
  def render(assigns) do
    all = (assigns.tools.ok? && assigns.tools.result) || []
    kept = Enum.filter(all, &Page.tool_hit?(&1, blank(assigns.q)))
    pages = max(1, ceil(length(kept) / @per))
    page = assigns.page |> max(1) |> min(pages)

    assigns =
      assign(assigns,
        all: all,
        shown: Enum.slice(kept, (page - 1) * @per, @per),
        pages: pages,
        at: page,
        groups_id: @groups,
        called_id: @called
      )

    ~H"""
    <div class="flex min-w-0 flex-col gap-4">
      <.live_component
        module={ClientGroups}
        id={@groups_id}
        actor={@context.actor}
        client={@record}
        change?={"change_scope" in (@context[:heads] || [])}
      />
      <.live_component
        :if={@called.ok?}
        module={ServerTools}
        id={@called_id}
        actor={@context.actor}
        site_id={@record.site_id}
        client={@record.id}
        group={@group.ok? && @group.result}
        tools={@called.result}
        title={gettext("Tools it called today")}
        sub={gettext("Press one to open it.")}
        foot={
          gettext(
            "Today is the UTC day. What the hub itself offers, such as find_tools, is not counted."
          )
        }
        empty={called_none(@record)}
      />
      <.all {assigns} />
    </div>
    """
  end

  defp called_none(%{revoked_at: %DateTime{}}),
    do: gettext("It is revoked, so it calls nothing.")

  defp called_none(_client), do: gettext("It has not called a tool today.")

  # Every tool it may call.
  defp all(assigns) do
    ~H"""
    <section
      class="rounded-2xl border border-[#ecebe6] bg-white p-4 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid="hub-client-tools"
    >
      <div class="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Every tool it may call")}
          </h2>
          <div
            class="mt-0.5 text-[12px] font-medium text-[#6f6d68]"
            data-testid="hub-client-tools-count"
          >
            {count_text(@tools, length(@all), @record)}
          </div>
        </div>
        <form
          id={@id <> "-find"}
          phx-change="find"
          phx-submit="find"
          phx-target={@myself}
          class="w-full max-w-[260px] max-[640px]:max-w-none"
        >
          <input
            type="search"
            name="q"
            value={@q}
            placeholder={gettext("Find a tool")}
            phx-debounce="250"
            autocomplete="off"
            class="h-9 w-full rounded-lg border border-[#e4e2dc] px-3 text-[12.5px] font-medium text-[#17161a]"
            data-testid="hub-client-tools-find"
          />
        </form>
      </div>

      <div
        :if={@tools.failed}
        class="mt-3 py-4 text-center text-[12.5px] font-medium text-[#b4233c]"
        data-testid="hub-client-tools-failed"
      >
        {gettext("What it may call could not be read. Open the tab again in a moment.")}
      </div>

      <div :if={!@tools.ok? and !@tools.failed} class="mt-3 grid gap-2">
        <div :for={_row <- 1..3} class="h-9 animate-pulse rounded-lg bg-[#f2f1ec]"></div>
      </div>

      <div :if={@tools.ok?} class="mt-3 divide-y divide-[#f0efea]">
        <.link
          :for={tool <- @shown}
          navigate={Routes.tool_path(tool.name, nil, @record.site_id)}
          class="flex items-center justify-between gap-3 py-2 no-underline"
          data-testid="hub-client-tool"
          data-risk={tool.risk}
        >
          <span class="min-w-0">
            <span class={[
              "block truncate text-[12.5px] font-bold text-[#17161a]",
              Components.mono_font()
            ]}>
              {tool.name}
            </span>
            <Cells.wire_name name={tool.name} full?={@full?.ok? and @full?.result} />
            <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">{tool.summary}</span>
          </span>
          <span class={[
            "shrink-0 rounded-full px-2 py-0.5 text-[11px] font-bold",
            elem(Page.risk_pill(tool.risk), 1)
          ]}>
            {elem(Page.risk_pill(tool.risk), 0)}
          </span>
        </.link>
        <div
          :if={@shown == []}
          class="py-4 text-center text-[12.5px] font-medium text-[#6f6d68]"
          data-testid="hub-client-tools-none"
        >
          {(@q != "" && gettext("No tool it may call fits \"{$q}\".", q: @q)) ||
            gettext("It may call no tool: it finds nothing at its address.")}
        </div>
      </div>

      <div
        :if={@pages > 1}
        class="mt-3 flex items-center justify-end gap-2 text-[12px] font-semibold text-[#5c5a54]"
        data-testid="hub-client-tools-pages"
      >
        <button
          type="button"
          phx-click="page"
          phx-value-page={@at - 1}
          phx-target={@myself}
          disabled={@at == 1}
          class="rounded-lg border border-[#e4e2dc] px-2.5 py-1 disabled:opacity-40"
          data-testid="hub-client-tools-prev"
        >
          {gettext("Back")}
        </button>
        <span>{gettext("Page {$at} of {$pages}", at: @at, pages: @pages)}</span>
        <button
          type="button"
          phx-click="page"
          phx-value-page={@at + 1}
          phx-target={@myself}
          disabled={@at == @pages}
          class="rounded-lg border border-[#e4e2dc] px-2.5 py-1 disabled:opacity-40"
          data-testid="hub-client-tools-next"
        >
          {gettext("Next")}
        </button>
      </div>
    </section>
    """
  end

  defp blank(""), do: nil
  defp blank(q), do: q

  defp count_text(%{failed: failed}, _count, _client) when not is_nil(failed),
    do: gettext("Not read")

  defp count_text(%{ok?: false}, _count, _client), do: gettext("Reading what it may call…")

  defp count_text(_read, count, %{group: group, read_only: read_only}) do
    tools =
      gettext(".input {$count :number}\n.match $count\none {{1 tool}}\n* {{{$count} tools}}",
        count: count
      )

    case read_only do
      true ->
        gettext("{$tools} at /mcp/{$path}, read only",
          tools: tools,
          path: Facts.group_path(group)
        )

      false ->
        gettext("{$tools} at /mcp/{$path}", tools: tools, path: Facts.group_path(group))
    end
  end
end
