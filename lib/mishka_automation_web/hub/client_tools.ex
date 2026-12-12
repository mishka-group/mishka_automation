# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ClientTools do
  @moduledoc """
  One client's "What it may call" tab (#182, `automation.hub.client`, key `tools`): the tools an
  agent with this key finds at its group's address today, as the hub works it out on each call
  (`MishkaAutomation.Hub.Catalog.for/2` for the client's person, site, group and read-only
  mark), searchable by words and ten to a page, each a link to the tool's own page.

  The person's permissions are read once after the tab opens, in one query; the list is the
  catalogue, which reads none. A revoked or ended client lists nothing: it finds nothing any more.

  ## Test ids

  `hub-client-tools`, `hub-client-tools-count`, `hub-client-tools-find`, `hub-client-tool`
  (`data-risk`), `hub-client-tools-none`, `hub-client-tools-pages`, `hub-client-tools-next`,
  `hub-client-tools-prev`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Caller, Catalog, Group}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Library.Page

  @per 10

  @impl true
  def mount(socket), do: {:ok, assign(socket, q: "", page: 1)}

  @impl true
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :record, :context]))
      |> read_once()

    {:ok, new_socket}
  end

  defp read_once(%{assigns: %{tools: _read}} = socket), do: socket

  defp read_once(%{assigns: %{record: client}} = socket) do
    assign_async(socket, :tools, fn -> {:ok, %{tools: tools(client)}} end)
  end

  defp tools(%{revoked_at: %DateTime{}}), do: []

  defp tools(client) do
    with false <- ended?(client),
         {:ok, %{user: %{} = user}} <-
           Ash.load(client, [user: [permissions: [:name]]], authorize?: false),
         {:ok, caller} <- caller(client, user) do
      Catalog.for(caller, client.group)
    else
      _nothing -> []
    end
  end

  defp ended?(%{ends_at: %DateTime{} = ends_at}),
    do: DateTime.before?(ends_at, DateTime.utc_now())

  defp ended?(_client), do: false

  defp caller(client, user),
    do:
      Caller.builder(%{
        user: user,
        site_id: client.site_id,
        client_id: client.id,
        client_name: client.name,
        group: client.group,
        read_only: client.read_only,
        calls_a_minute: client.calls_a_minute
      })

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
        at: page
      )

    ~H"""
    <section
      class="rounded-2xl border border-[#ecebe6] bg-white p-4 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid="hub-client-tools"
    >
      <div class="flex flex-wrap items-center justify-between gap-2">
        <div>
          <div class="text-[14px] font-extrabold text-[#17161a]">{gettext("What it may call")}</div>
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

      <div :if={!@tools.ok?} class="mt-3 grid gap-2">
        <div :for={_row <- 1..3} class="h-9 animate-pulse rounded-lg bg-[#f2f1ec]"></div>
      </div>

      <div :if={@tools.ok?} class="mt-3 divide-y divide-[#f0efea]">
        <.link
          :for={tool <- @shown}
          navigate={Routes.tool_path(tool.name)}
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
          {(@q != "" && gettext(~s(No tool it may call fits "%{q}".), q: @q)) ||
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
        <span>{gettext("Page %{at} of %{pages}", at: @at, pages: @pages)}</span>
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

  defp path(key) do
    case Catalog.group(key) do
      nil -> key
      group -> Group.address(group)
    end
  end

  defp blank(""), do: nil
  defp blank(q), do: q

  defp count_text(%{ok?: false}, _count, _client), do: gettext("Reading what it may call…")

  defp count_text(_read, count, %{group: group, read_only: read_only}) do
    tools = ngettext("1 tool", "%{count} tools", count)

    case read_only do
      true -> gettext("%{tools} at /mcp/%{path}, read only", tools: tools, path: path(group))
      false -> gettext("%{tools} at /mcp/%{path}", tools: tools, path: path(group))
    end
  end
end
