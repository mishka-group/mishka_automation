# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.McpTools do
  @moduledoc """
  One MCP's Tools tab (#188, design board MCP, Tools; `automation.hub.mcp`, key `tools`): its
  tools, twenty a page, each with its source, its risk, what an agent on it may do (the hub's
  verdict with the MCP's own rules, #193: runs alone, asks first, only a person, never, off, or
  not offered when nothing offers it now) and its calls today on this MCP
  (`MishkaAutomation.Hub.Numbers.calls_today/5`, one aggregate a page; every site's together on
  All sites), each a link to the tool's page; then "What I get": pick one of the people (`MishkaAutomation.Hub.Page.McpPage.people/2`)
  and read, tool by tool, whether they get it and why
  (`MishkaAutomation.Hub.Page.McpPage.what_gets/2`, as a key that may change things).

  The site's tool choices are read once (no query, the settings cache), and again when the site
  turns a tool off or sets its policy (the page sends `reread: true`, with the picked person's list
  read again); the people after the tab opens, one read, on All sites those of the site a master picks
  there ("Site"), whose own view of the MCP then answers; a person's list once a pick, one read of
  their permissions.

  ## Test ids

  `hub-mcp-tools`, `hub-mcp-tool` (with `data-tool`, `data-here`), `hub-mcp-tool-policy`,
  `hub-mcp-tool-calls` (`data-calls`, empty until read),
  `hub-mcp-tools-pages`, `hub-mcp-tools-next`, `hub-mcp-tools-prev`, `hub-mcp-gets`,
  `hub-mcp-gets-person` (each with `data-user`, `aria-checked`), `hub-mcp-got` (with `data-tool`,
  `data-gets`), `hub-mcp-gets-none`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Numbers
  alias MishkaAutomation.Hub.Page.{Facts, McpPage}
  alias MishkaAutomation.Hub.ToolVectors
  alias MishkaAutomation.People
  alias MishkaAutomation.Scope
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Control.SitePick
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaAutomationWeb.Library.Page
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView.AsyncResult

  @per 20

  @impl true
  def mount(socket) do
    new_socket =
      assign(socket,
        page: 1,
        picked: nil,
        people: AsyncResult.loading(),
        calls: AsyncResult.loading(),
        gets: nil,
        gets_on: nil
      )

    {:ok, new_socket}
  end

  @impl true
  def update(%{reread: true}, socket) do
    new_socket =
      socket
      |> assign(:policies, choices(socket.assigns.record))
      |> read_gets()

    {:ok, new_socket}
  end

  def update(%{site_picked: site_id}, %{assigns: %{record: %{site_id: nil}}} = socket) do
    %{record: view, context: %{actor: master}} = socket.assigns
    {:ok, on_site} = master |> Scope.on_site(site_id) |> McpPage.read(view.key)

    new_socket =
      socket
      |> assign(gets_on: on_site, picked: nil, gets: nil, people: AsyncResult.loading())
      |> start_people(on_site)

    {:ok, new_socket}
  end

  def update(%{site_picked: _site_id}, socket), do: {:ok, socket}

  def update(assigns, socket) do
    view = assigns.record

    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :record, :context]))
      |> assign(:policies, choices(view))
      |> read_people(view)
      |> read_calls()

    {:ok, new_socket}
  end

  defp read_calls(socket) do
    view = socket.assigns.record
    names = view.tools |> shown(socket.assigns.page) |> Enum.map(& &1.name)
    scope = Numbers.scope(socket.assigns.context[:actor], view.site_id)

    MishkaGervaz.Messages.assign_async(socket, :calls, fn ->
      with {:ok, calls} <- Numbers.calls_today(scope, view.key, :tool, names),
           do: {:ok, %{calls: calls}}
    end)
  end

  defp shown(tools, page) do
    at = page |> max(1) |> min(pages(tools))
    Enum.slice(tools, (at - 1) * @per, @per)
  end

  defp pages(tools), do: max(1, ceil(length(tools) / @per))

  defp choices(view), do: {Facts.tool_choices(view.site_id), view.group}

  # What the picked person gets, read again after a pick or a change of the site's tool choices;
  # nothing while no one of the people read is picked.
  defp read_gets(%{assigns: %{picked: id, people: people} = assigns} = socket) do
    view = assigns.gets_on || assigns.record

    case Enum.find((people.ok? && people.result) || [], &(&1.id == id)) do
      nil ->
        assign(socket, :picked, nil)

      person ->
        MishkaGervaz.Messages.assign_async(socket, :gets, fn ->
          {:ok, %{gets: McpPage.what_gets(view, person)}}
        end)
    end
  end

  defp read_people(%{assigns: %{people_of: key}} = socket, %{key: key}), do: socket

  defp read_people(socket, view) do
    socket
    |> assign(:people_of, view.key)
    |> start_people(view)
  end

  defp start_people(socket, view) do
    MishkaGervaz.Messages.assign_async(socket, :people, fn ->
      {:ok, %{people: McpPage.people(view)}}
    end)
  end

  @impl true
  def handle_event("page", %{"page" => page}, socket) do
    case Integer.parse(to_string(page)) do
      {number, ""} -> {:noreply, socket |> assign(:page, number) |> read_calls()}
      _bad -> {:noreply, socket}
    end
  end

  def handle_event("pick", %{"user" => id}, socket) do
    new_socket =
      socket
      |> assign(:picked, id)
      |> read_gets()

    {:noreply, new_socket}
  end

  @impl true
  def render(assigns) do
    tools = assigns.record.tools
    pages = pages(tools)
    people = (assigns.people.ok? && assigns.people.result) || []

    assigns =
      assign(assigns,
        shown: shown(tools, assigns.page),
        pages: pages,
        at: assigns.page |> max(1) |> min(pages),
        calls_of: (assigns.calls.ok? && assigns.calls.result) || %{},
        people_list: people,
        picks?:
          is_nil(assigns.record.site_id) and match?(%{site_id: nil}, assigns.context[:actor]),
        person: Enum.find(people, &(&1.id == assigns.picked))
      )

    ~H"""
    <div class="flex flex-col gap-3.5">
      <section class={MishkaAutomationWeb.Hub.McpTabs.card()} data-testid="hub-mcp-tools">
        <MishkaAutomationWeb.Hub.McpTabs.card_head
          title={gettext("Its tools")}
          sub={
            (@record.built_in? &&
               gettext("The tools in code this MCP holds. Press a tool to open it.")) ||
              gettext(
                "Picked by name. A tool that is gone later is not offered, and nothing fails. Press a tool to open it."
              )
          }
        />
        <div class="grid grid-cols-[minmax(0,2fr)_minmax(0,1fr)_130px_120px_90px] gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2 text-[10.5px] font-bold uppercase tracking-[0.08em] text-[#8a877f] max-[980px]:hidden">
          <span>{gettext("Tool")}</span>
          <span>{gettext("Source")}</span>
          <span>{gettext("Risk")}</span>
          <span>
            {(@record.site_id && gettext("On this site")) || gettext("On every site")}
          </span>
          <span>{gettext("Calls today")}</span>
        </div>
        <.link
          :for={tool <- @shown}
          navigate={Routes.tool_path(tool.name, nil, @record.site_id)}
          class="grid grid-cols-[minmax(0,2fr)_minmax(0,1fr)_130px_120px_90px] items-center gap-3 border-b border-[#f4f3ef] px-5 py-2.5 no-underline max-[980px]:grid-cols-2"
          data-testid="hub-mcp-tool"
          data-tool={tool.name}
          data-here={to_string(tool.here?)}
          data-open={to_string(Map.get(tool, :open?, true))}
        >
          <span class="min-w-0 max-[980px]:col-span-2">
            <Cells.tool_name name={tool.name} />
            <Cells.wire_name name={tool.name} full?={full?(@record)} />
            <span
              class="line-clamp-2 text-[11.5px] font-medium text-[#6f6d68]"
              title={tool.summary}
            >
              {tool.summary ||
                (!tool.here? && gettext("No extension or outside server offers it now")) || ""}
            </span>
          </span>
          <span class="truncate text-xs font-medium text-[#3a382f]">
            {tool.source || gettext("none")}
          </span>
          <span>
            <span class={[
              "inline-flex rounded-full px-2 py-0.5 text-[11px] font-bold",
              risk_class(tool)
            ]}>
              {risk_text(tool)}
            </span>
          </span>
          <span>
            <span
              class={[
                "inline-flex rounded-full px-2 py-0.5 text-[11px] font-bold",
                policy_class(policy(tool, @policies))
              ]}
              data-testid="hub-mcp-tool-policy"
              data-cap={policy(tool, @policies)}
            >
              {policy_text(policy(tool, @policies))}
            </span>
            <span
              :if={asks_when = beside(tool, @policies)}
              class="mt-1 block text-[11px] font-medium leading-[1.35] text-[#8a5a00]"
              data-testid="hub-mcp-tool-asks-when"
            >
              {asks_when}
            </span>
          </span>
          <span
            class="text-[12.5px] font-semibold text-[#17161a]"
            data-testid="hub-mcp-tool-calls"
            data-calls={Map.get(@calls_of, tool.name)}
          >
            {(@calls_of[tool.name] && Localized.number(@calls_of[tool.name])) || "—"}
          </span>
        </.link>
        <div
          :if={@pages > 1}
          class="flex items-center justify-end gap-2 px-5 py-2.5 text-[12px] font-semibold text-[#5c5a54]"
          data-testid="hub-mcp-tools-pages"
        >
          <button
            type="button"
            phx-click="page"
            phx-value-page={@at - 1}
            phx-target={@myself}
            disabled={@at == 1}
            class="cursor-pointer rounded-lg border border-[#e4e2dc] bg-white px-2.5 py-1 disabled:opacity-40"
            data-testid="hub-mcp-tools-prev"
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
            class="cursor-pointer rounded-lg border border-[#e4e2dc] bg-white px-2.5 py-1 disabled:opacity-40"
            data-testid="hub-mcp-tools-next"
          >
            {gettext("Next")}
          </button>
        </div>
        <div class="px-5 py-[11px] text-[11.5px] font-medium text-[#6f6d68]">
          {foot_text(@record)}
        </div>
      </section>

      <section class={MishkaAutomationWeb.Hub.McpTabs.card()} data-testid="hub-mcp-gets">
        <div class="flex flex-wrap items-start justify-between gap-3 px-5 pt-[18px] pb-3">
          <div class="min-w-0 max-w-[620px]">
            <h2 class={["m-0 text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("What I get")}
            </h2>
            <p class="m-0 mt-0.5 text-xs font-medium text-[#6f6d68]">
              {gettext(
                "The list a person gets on this address: its tools, cut to what that person may use now. Pick a person to see why a key does not see a tool."
              )}
            </p>
          </div>
          <.live_component
            :if={@picks?}
            module={SitePick}
            id="hub-mcp-gets-site"
            current_user={@context.actor}
            chosen={@gets_on && @gets_on.site_id}
            told={{__MODULE__, @id}}
            every_site={false}
            testid="hub-mcp-gets-site"
          />
          <div
            :if={@people_list != []}
            class="flex flex-wrap gap-[3px] rounded-[10px] border border-[#ecebe6] bg-[#f6f5f2] p-[3px]"
            role="radiogroup"
            aria-label={gettext("Pick a person")}
          >
            <button
              :for={person <- @people_list}
              type="button"
              role="radio"
              aria-checked={to_string(person.id == @picked)}
              phx-click="pick"
              phx-value-user={person.id}
              phx-target={@myself}
              class={[
                "h-7 cursor-pointer rounded-[7px] px-3 text-[11.5px] font-bold whitespace-nowrap",
                (person.id == @picked &&
                   "bg-white text-[#17161a] shadow-[0_1px_2px_rgba(30,28,24,0.1)]") ||
                  "text-[#6f6d68]"
              ]}
              data-testid="hub-mcp-gets-person"
              data-user={person.id}
            >
              {People.shown(person, @context[:actor])}
            </button>
          </div>
        </div>
        <div :if={!@people.ok?} class="mk-late px-5 pb-4">
          <span class="mk-skel block h-9 rounded-xl"></span>
        </div>
        <div
          :if={@people.ok? and @people_list == []}
          class="mx-5 mb-4 rounded-xl border border-dashed border-[#e1dfd8] px-4 py-5 text-center text-xs font-medium text-[#6f6d68]"
          data-testid="hub-mcp-gets-none"
        >
          {none_text(@gets_on || @record)}
        </div>
        <div
          :if={@people_list != [] and is_nil(@person)}
          class="px-5 pb-4 text-xs font-medium text-[#6f6d68]"
        >
          {gettext("Pick a person above.")}
        </div>
        <div :if={@person && @gets && !@gets.ok?} class="mk-late px-5 pb-4">
          <span class="mk-skel block h-9 rounded-xl"></span>
        </div>
        <div :if={@person && @gets && @gets.ok?}>
          <div class="grid grid-cols-[minmax(0,1.4fr)_140px_minmax(0,2fr)] gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2 text-[10.5px] font-bold uppercase tracking-[0.08em] text-[#8a877f] max-[980px]:hidden">
            <span>{gettext("Tool")}</span>
            <span>{gettext("They get it")}</span>
            <span>{gettext("Why")}</span>
          </div>
          <div
            :for={got <- @gets.result}
            class="grid grid-cols-[minmax(0,1.4fr)_140px_minmax(0,2fr)] items-center gap-3 border-b border-[#f4f3ef] px-5 py-2.5 max-[980px]:grid-cols-1 max-[980px]:gap-1"
            data-testid="hub-mcp-got"
            data-tool={got.name}
            data-gets={got.gets}
          >
            <span class="min-w-0">
              <span class={[
                "block truncate text-[12.5px] font-bold text-[#17161a]",
                Components.mono_font()
              ]}>
                {got.name}
              </span>
              <Cells.wire_name name={got.name} full?={full?(@record)} />
            </span>
            <span>
              <span class={[
                "inline-flex rounded-full px-2 py-0.5 text-[11px] font-bold",
                got_class(got.gets)
              ]}>
                {got_text(got.gets)}
              </span>
            </span>
            <span class="text-xs font-medium text-[#3a382f]">{why_text(
              got.why,
              People.shown(@person, @context[:actor])
            )}</span>
          </div>
          <div class="px-5 py-[11px] text-[11.5px] font-medium text-[#6f6d68]">
            {gettext(
              "{$got} of {$count} tools. Read again on every call, so a change of permission shows at once.",
              got: Enum.count(@gets.result, &(&1.gets != :no)),
              count: length(@gets.result)
            )}
          </div>
        </div>
      </section>
    </div>
    """
  end

  defp foot_text(%{built_in?: true} = view),
    do: gettext("Its tools come from code. {$mode}", mode: mode_words(view))

  defp foot_text(view) do
    case McpPage.gone(view) do
      0 ->
        mode_words(view)

      gone ->
        gettext(
          ".input {$count :number}\n.match $count\none {{1 of its tools is not on this site now. {$mode}}}\n* {{{$count} of its tools are not on this site now. {$mode}}}",
          count: gone,
          mode: mode_words(view)
        )
    end
  end

  defp full?(%{group: %{mode: :full}}), do: true
  defp full?(_view), do: false

  defp listing(%{group: %{mode: mode}}), do: mode
  defp listing(%{tools: tools}), do: MishkaAutomation.HubMcp.mode(tools)

  # How it really lists (its group's mode after its own choice and the budget,
  # `MishkaAutomation.Hub.Protocol.Full.as_listed/3`).
  defp mode_words(view) do
    case {listing(view), ToolVectors.found_by(view.site_id)} do
      {:full, _found_by} -> gettext("An agent sees them all at once.")
      {:search, :meaning} -> gettext("An agent finds them by words and by meaning.")
      {:search, :words} -> gettext("An agent finds them by words.")
    end
  end

  defp none_text(%{access: :people}),
    do: gettext("Nobody is on its list yet. Add people on the People tab.")

  defp none_text(%{site_id: nil}),
    do: gettext("A person gets the tools of their own site. Pick it above.")

  defp none_text(_view), do: gettext("Nobody has a key or a sign-in on it yet.")

  defp policy(%{open?: false}, _policies), do: :no_longer_open
  defp policy(%{here?: false}, _policies), do: :gone

  defp policy(tool, {choices, group}), do: Facts.tool_standing(tool, choices, group)

  defp beside(%{open?: false}, _policies), do: nil
  defp beside(%{here?: false}, _policies), do: nil
  defp beside(tool, {choices, group}), do: Facts.tool_beside(tool, choices, group)

  defp policy_text(:alone), do: gettext("Runs alone")
  defp policy_text(:ask), do: gettext("Asks first")
  defp policy_text(:person), do: gettext("Only a person")
  defp policy_text(:never), do: gettext("Never")
  defp policy_text(:off), do: gettext("Off on this site")
  defp policy_text(:no_longer_open), do: gettext("No longer open to anyone")
  defp policy_text(_gone), do: gettext("Not offered")

  defp policy_class(:alone), do: "bg-[#edf7f1] text-[#177a53]"
  defp policy_class(:ask), do: "bg-[#fdf3dc] text-[#8a5a00]"
  defp policy_class(_never), do: "bg-[#fbeef1] text-[#a23a52]"

  defp risk_text(%{here?: false}), do: gettext("Gone")
  defp risk_text(tool), do: tool.risk |> Page.risk_pill() |> elem(0)

  defp risk_class(%{here?: false}), do: "bg-[#fbeef1] text-[#a23a52]"
  defp risk_class(tool), do: tool.risk |> Page.risk_pill() |> elem(1)

  defp got_text(:yes), do: gettext("In their list")
  defp got_text(:asks), do: gettext("Asks first")
  defp got_text(:no), do: gettext("Not in their list")

  defp got_class(:yes), do: "bg-[#edf7f1] text-[#177a53]"
  defp got_class(:asks), do: "bg-[#fdf3dc] text-[#8a5a00]"
  defp got_class(:no), do: "bg-[#fbeef1] text-[#a23a52]"

  defp why_text(:held, _name), do: gettext("Its permission is held")
  defp why_text(:asks, _name), do: gettext("Asks first: a person answers a card")
  defp why_text(:not_here, _name), do: gettext("No extension or outside server offers it now")
  defp why_text(:off, _name), do: gettext("The site turned it off, or set it to Never")

  defp why_text(:paused, _name),
    do: gettext("This MCP is paused. Nobody gets its tools until it is resumed.")

  defp why_text(:may_not_use, name),
    do: gettext("{$name} may not use this MCP", name: name)

  defp why_text(:reads_only, _name),
    do: gettext("This MCP only reads, and it changes something")

  defp why_text(:staff_only, name),
    do: gettext("It is for staff, and {$name} is not staff", name: name)

  defp why_text({:needs, []}, _name), do: gettext("Not offered to them")

  defp why_text({:needs, needs}, name),
    do:
      gettext("Needs {$needs}, which {$name} does not hold",
        needs: Tools.needs_words(needs),
        name: name
      )
end
