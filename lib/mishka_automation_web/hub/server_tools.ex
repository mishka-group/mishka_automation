# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ServerTools do
  @moduledoc """
  The Tools tab of one server of the MCP hub (#66, design board Server), an outside server's or an
  inside one's: its tools, twenty a page and searchable by words, each with its risk, its calls
  today and what an agent may do with it on the site (`MishkaAutomation.Hub.Page.Facts.tool_standing/3`),
  each a link to its page in the Library, where the site changes it.

      <.live_component
        module={MishkaAutomationWeb.Hub.ServerTools}
        id="hub-server-tools"
        actor={@context.actor}
        site_id={@record.site_id}
        tools={MishkaAutomation.Hub.Servers.hub_tools(@record)}
      />

  One client's "Tools it called today" is this block too: `title`, `sub` and `foot` are its own
  words, `client` the id whose calls are counted, and `group` the client's group
  (`MishkaAutomation.Hub.Group`), whose rules count in what an agent may do.

  `confirm?` draws Confirm beside a tool its server says only reads and nobody confirmed yet
  (ADR 0046), `off?` says the server offers none of them now (paused or removed), `empty` is the
  sentence of a server with no tool, and `:actions` buttons of the head; their presses go to the
  page. The calls are one aggregate for the tools drawn, read when they change and when the page
  sends `reread: true` (the hub or the site's tool choices changed).

  ## Test ids

  `hub-server-tools`, `hub-server-tools-find`, `hub-server-tool` (with `data-tool`,
  `data-policy`), `hub-server-tool-calls` (`data-calls`, empty until read),
  `hub-server-tool-confirm`, `hub-server-tools-none`, `hub-server-tools-pages`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Numbers
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Hub.ServerCells
  alias MishkaAutomationWeb.Library.Page
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView.AsyncResult

  @per 20
  @cols "grid-cols-[minmax(0,1.8fr)_190px_110px_130px]"

  @impl true
  def mount(socket) do
    new_socket =
      assign(socket,
        q: "",
        page: 1,
        confirm?: false,
        off?: false,
        empty: nil,
        title: nil,
        sub: nil,
        foot: nil,
        client: nil,
        group: nil,
        actions: [],
        counted: nil,
        calls: AsyncResult.loading()
      )

    {:ok, new_socket}
  end

  @impl true
  def update(%{reread: true}, socket) do
    new_socket =
      socket
      |> choices()
      |> read_calls()

    {:ok, new_socket}
  end

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(
        Map.take(
          assigns,
          [:id, :actor, :site_id, :tools, :confirm?, :off?, :empty, :actions] ++
            [:title, :sub, :foot, :client, :group]
        )
      )
      |> choices()
      |> read_drawn()

    {:ok, new_socket}
  end

  defp choices(socket),
    do: assign(socket, :choices, Facts.tool_choices(socket.assigns.site_id))

  # The calls of the tools drawn, read again only when other tools are drawn.
  defp read_drawn(socket) do
    case names(socket) do
      names when names == socket.assigns.counted -> socket
      _others -> read_calls(socket)
    end
  end

  defp read_calls(%{assigns: %{actor: actor, site_id: site_id, client: client}} = socket) do
    names = names(socket)
    by = client && {:client, client}
    scope = Numbers.scope(actor, site_id)

    socket
    |> assign(:counted, names)
    |> MishkaGervaz.Messages.assign_async(:calls, fn ->
      with {:ok, calls} <- Numbers.calls_today(scope, by, :tool, names),
           do: {:ok, %{calls: calls}}
    end)
  end

  defp names(%{assigns: assigns}),
    do: assigns |> drawn(assigns.page) |> elem(0) |> Enum.map(& &1.name)

  # The tools drawn now, the page they are and how many pages there are.
  defp drawn(%{tools: tools, q: q}, page) do
    kept = Enum.filter(tools, &Page.tool_hit?(&1, (q != "" && q) || nil))
    pages = max(1, ceil(length(kept) / @per))
    at = page |> max(1) |> min(pages)
    {Enum.slice(kept, (at - 1) * @per, @per), at, pages}
  end

  @impl true
  def handle_event("find", %{"q" => q}, socket) when is_binary(q) do
    new_socket =
      socket
      |> assign(q: q |> String.trim() |> String.slice(0, 120), page: 1)
      |> read_drawn()

    {:noreply, new_socket}
  end

  def handle_event("page", %{"page" => page}, socket) do
    case Integer.parse(to_string(page)) do
      {number, ""} -> {:noreply, socket |> assign(:page, number) |> read_drawn()}
      _bad -> {:noreply, socket}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    {shown, at, pages} = drawn(assigns, assigns.page)

    rows =
      for tool <- shown,
          do: %{
            tool: tool,
            standing: standing(tool, assigns.off?, assigns.choices, assigns.group),
            risk: Page.risk_pill(tool.risk)
          }

    assigns =
      assign(assigns,
        rows: rows,
        at: at,
        pages: pages,
        cols: @cols,
        find?: length(assigns.tools) > @per or assigns.q != "",
        calls_of: (assigns.calls.ok? && assigns.calls.result) || %{}
      )

    ~H"""
    <div id={@id} class="min-w-0">
      <Components.block
        title={@title || gettext("Its tools")}
        sub={
          @sub ||
            gettext(
              "What each one may do on this site. A step or a key can be stricter. Press a tool to open it in the Library, where it is changed."
            )
        }
        testid="hub-server-tools"
      >
        <:actions>
          <form
            :if={@find?}
            id={@id <> "-find"}
            phx-change="find"
            phx-submit="find"
            phx-target={@myself}
            class="w-[220px] max-[640px]:w-full"
          >
            <input
              type="search"
              name="q"
              value={@q}
              aria-label={gettext("Find a tool")}
              placeholder={gettext("Find a tool")}
              phx-debounce="250"
              autocomplete="off"
              class="h-9 w-full rounded-lg border border-[#e4e2dc] bg-white px-3 text-[12.5px] font-medium text-[#17161a]"
              data-testid="hub-server-tools-find"
            />
          </form>
          {render_slot(@actions)}
        </:actions>

        <Components.list_head :if={@tools != []} cols={@cols} class={Components.card_mode(:head)}>
          <span>{gettext("Tool")}</span>
          <span>{gettext("Risk")}</span>
          <span class="text-right">{gettext("Calls today")}</span>
          <span>{gettext("On this site")}</span>
        </Components.list_head>

        <Components.list_state
          :if={@rows == []}
          status={:empty}
          title={(@tools == [] && gettext("No tools")) || gettext("No tool fits \"{$q}\"", q: @q)}
          text={@tools == [] && @empty}
          testid="hub-server-tools-none"
        />

        <div class="max-[980px]:px-5 max-[980px]:pt-1">
          <div
            :for={row <- @rows}
            class={[
              "mk-row relative grid items-center gap-3 border-b border-[#f0efea] px-5 py-3",
              @cols,
              Components.card_mode(:row),
              "max-[980px]:bg-white"
            ]}
            data-testid="hub-server-tool"
            data-tool={row.tool.name}
            data-policy={row.standing}
          >
            <span class={["min-w-0", Components.card_mode(:wide)]}>
              <.link
                navigate={Routes.tool_path(row.tool.name, "policy", @site_id)}
                class={[
                  Components.mono_font(),
                  "block truncate text-[12px] font-bold text-[#17161a] no-underline after:absolute after:inset-0"
                ]}
              >
                {row.tool.name}
              </.link>
              <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
                {row.tool.summary || "—"}
              </span>
            </span>
            <span class={["min-w-0", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Risk")}</Components.card_label>
              <span class={[
                "inline-flex rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
                elem(row.risk, 1)
              ]}>
                {elem(row.risk, 0)}
              </span>
              <span
                :if={claims?(row.tool)}
                class="mt-1 block text-[11px] font-medium text-[#6f6d68]"
              >
                {gettext("Says it only reads")}
                <button
                  :if={@confirm?}
                  type="button"
                  phx-click="confirm_reads"
                  phx-value-tool={row.tool.name}
                  aria-label={gettext("Confirm that {$name} only reads", name: row.tool.name)}
                  class="relative z-[1] ml-1 cursor-pointer border-0 bg-transparent p-0 text-[11.5px] font-bold text-[#4f4bcc] max-[980px]:py-3"
                  data-testid="hub-server-tool-confirm"
                >
                  {gettext("Confirm")}
                </button>
              </span>
            </span>
            <span class={[
              Components.mono_font(),
              "text-right text-xs text-[#17161a]",
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Calls today")}</Components.card_label>
              <span
                data-testid="hub-server-tool-calls"
                data-calls={Map.get(@calls_of, row.tool.name)}
              >
                {(@calls_of[row.tool.name] && Localized.number(@calls_of[row.tool.name])) || "—"}
              </span>
            </span>
            <span class={Components.card_mode(:cell)}>
              <Components.card_label>{gettext("On this site")}</Components.card_label>
              <span class={[
                "inline-flex rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
                ServerCells.standing_class(row.standing)
              ]}>
                {ServerCells.standing_text(row.standing)}
              </span>
            </span>
          </div>
        </div>

        <div class="flex flex-wrap items-center justify-between gap-3 px-5 py-3">
          <p class="m-0 min-w-0 flex-[1_1_260px] text-[11.5px] font-medium text-[#6f6d68]">
            {@foot || foot(@confirm?)}
          </p>
          <Components.pager
            :if={@pages > 1}
            page={@at}
            pages={@pages}
            target={@myself}
            testid="hub-server-tools-pages"
          />
        </div>
      </Components.block>
    </div>
    """
  end

  defp standing(_tool, true, _choices, _group), do: :off
  defp standing(tool, _off?, choices, group), do: Facts.tool_standing(tool, choices, group)

  defp claims?(%{claim: %{says: :reads, confirmed?: false}}), do: true
  defp claims?(_tool), do: false

  defp foot(true),
    do:
      gettext(
        "A tool the server adds later starts with the first rule its form sets, until the site chooses for it."
      )

  defp foot(false),
    do:
      gettext(
        "Its tools are the actions its extension declares, so they change with its version."
      )
end
