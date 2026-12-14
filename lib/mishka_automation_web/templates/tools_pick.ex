# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.ToolsPick do
  @moduledoc """
  The tools picker of the New MCP form (#188, design board Hub, "New MCP"): a mishka_gervaz field
  type of its own (`field :tools, MishkaAutomationWeb.Templates.ToolsPick`) over the tools of the
  form's site, searched and ticked by name.

  Its field type draws a live component of the same module, which reads the site's tools once
  (`MishkaAutomation.Hub.Catalog.site_library/1`: what the site offers, the tools the hub page
  counts, from the catalogue in memory and one read of the site's outside servers) and again only when a master picks another site; a search, a source chip,
  "Only reads" and a page change read nothing:

    * a word finds a tool by its name and by what it does, every word of it;
    * the source chips (each extension, each outside server, with how many tools it has) and
      "Only reads" narrow the list; 10 tools a page, with Back and Next, listed in full (the window scrolls, the list does not);
    * a tick keeps its pick across a search and a page; the picks are counted above the list
      ("3 picked"), each with one press that drops it.

  Each pick goes to the form with `MishkaGervaz.Form.Web.Live.put_values/2`, so the form checks it
  at once (`MishkaAutomation.Resources.Validations.HubMcpTools`) and draws its sentence under the
  field; the picks also ride in the form as hidden `form[tools][]` inputs, so a save carries them.
  A master on All sites picks the site first: until then the field says so and lists nothing. A
  form for every site (the hub's rules of All sites) hands `all_sites: true` in its defaults and
  lists every tool of the hub.

  A form whose "Who may use it" is Anyone (`access` `"open"`, #188 stage 7) lists only the tools
  open to anyone (`MishkaAutomation.Hub.Tool`'s `open_to: :anyone`, from the catalogue in
  memory), and says so above the list.

  Each row has an id of its tool (`<picker id>-row-<name, Base64>`) and the list is keyed by
  name, so a tick patches the row in place: the rows keep their order and their nodes, and the
  next press lands on the row it was aimed at. The picks' hidden inputs sit in a box of their own
  (`<picker id>-values`), so a tick that adds one never shifts the list's place among its
  siblings: the list stays the same node, the window keeps its scroll and the pressed row its
  focus. The source chips and each row's source carry the short names of the hub page's "What
  an agent may do" (`MishkaAutomation.Hub.Page.Agent.labels/1`), read once with the tools. The All chip counts the tools listed (on an open
  form, only those open to anyone).

  ## Enter in the search box

  Enter in a box inside a form submits it, and `Phoenix.LiveView.JS` cannot stop that. So the box
  marks the form while it has the focus (a hidden `tools_searching` input, set and cleared with
  `JS.set_attribute/2`), and this module, the form's `events` module, answers a save sent while
  it is marked with nothing. A press of the form's own button blurs the box first, so it saves.

  ## Test ids

  `tools-pick`, `tools-pick-search`, `tools-pick-reads`, `tools-pick-source` (with `data-source`),
  `tools-pick-row` (with `data-tool` and `aria-checked`), `tools-pick-back`, `tools-pick-next`,
  `tools-pick-page`, `tools-pick-count`, `tools-pick-picked` (each `tools-pick-drop`),
  `tools-pick-no-site`, `tools-pick-empty`, `tools-pick-open-only`, `tools-pick-values`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext
  use MishkaGervaz.Form.Web.Events

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.Hub.Page.Agent
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.{Components, Pickers}
  alias MishkaAutomationWeb.Library.Page
  alias Phoenix.LiveView.JS

  @page 10

  ## The field type

  @doc "Draws the picker for the form's `tools` field: the live component of this module."
  @impl MishkaGervaz.Form.Behaviours.FieldType
  def render(assigns, _config) do
    assigns =
      assigns
      |> assign(:site_id, Pickers.site_id(assigns.state) || every_site(assigns.state))
      |> assign(:open?, MishkaAutomationWeb.FormState.value(assigns.state, :access, "") == "open")
      |> assign(:picked, picks(assigns[:value]))
      |> assign(:form_id, assigns.static.id)

    ~H"""
    <.live_component
      module={__MODULE__}
      id={@form_id <> "-tools-pick"}
      form_id={@form_id}
      name={@name}
      site_id={@site_id}
      open?={@open?}
      picked={@picked}
    />
    """
  end

  # A form for every site (the hub's rules of All sites, #193) says so in its defaults
  # (`all_sites: true`): it lists every tool of the hub instead of asking for a site first.
  defp every_site(%{defaults: %{all_sites: true}}), do: :all_sites
  defp every_site(_state), do: nil

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def sanitize(value, _config), do: picks(value)

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def parse_params(value, _config), do: picks(value)

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def validate(value, _config), do: {:ok, value}

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def default_ui, do: %{type: :tools_pick}

  @doc "The picked names of a field value: a list, a map of the inputs' indexes, or nothing."
  @spec picks(term()) :: [String.t()]
  def picks(list) when is_list(list),
    do: list |> Enum.filter(&(is_binary(&1) and &1 != "")) |> Enum.uniq()

  def picks(%{} = map), do: map |> Enum.sort() |> Enum.map(&elem(&1, 1)) |> picks()
  def picks(_none), do: []

  ## The form's events

  @doc """
  The form's events: a save sent by Enter in the picker's search box is answered with nothing;
  every other event is the form's own.
  """
  @impl MishkaGervaz.Form.Web.Events
  def handle("save", %{"tools_searching" => "1"}, socket), do: {:noreply, socket}
  def handle(event, params, socket), do: super(event, params, socket)

  ## The live component

  @impl Phoenix.LiveComponent
  def mount(socket) do
    new_socket =
      assign(socket,
        q: "",
        source: nil,
        reads?: false,
        page: 1,
        offer: [],
        offer_site: :none,
        names: %{}
      )

    {:ok, new_socket}
  end

  @impl Phoenix.LiveComponent
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :form_id, :name, :site_id, :picked]))
      |> assign(:open?, Map.get(assigns, :open?, false))
      |> offered(assigns.site_id)

    {:ok, new_socket}
  end

  defp offered(%{assigns: %{offer_site: site_id}} = socket, site_id), do: socket

  defp offered(socket, site_id) when is_binary(site_id),
    do: site_id |> Catalog.site_library() |> offer(socket, site_id)

  defp offered(socket, :all_sites), do: nil |> Catalog.site_library() |> offer(socket, :all_sites)
  defp offered(socket, site_id), do: offer([], socket, site_id)

  defp offer(tools, socket, site_id),
    do: assign(socket, offer: tools, offer_site: site_id, page: 1, names: names(tools))

  # Each source's short name, read once with the tools: the same names as the hub page's "What an
  # agent may do" (`MishkaAutomation.Hub.Page.Agent.labels/1`).
  defp names(tools) do
    keys = tools |> Enum.uniq_by(& &1.source) |> Map.new(&{&1.source, Agent.source(&1)})
    labels = keys |> Map.values() |> Agent.labels()

    Map.new(keys, fn {source, key} ->
      {source, Gettext.dgettext(MishkaCmsCore.Gettext, "default", Map.fetch!(labels, key))}
    end)
  end

  @impl Phoenix.LiveComponent
  def handle_event("tools_search", %{"tools_q" => text}, socket),
    do: {:noreply, assign(socket, q: String.slice(text, 0, 100), page: 1)}

  def handle_event("tools_source", %{"source" => source}, socket) do
    source = if source in ["", socket.assigns.source], do: nil, else: source
    {:noreply, assign(socket, source: source, page: 1)}
  end

  def handle_event("tools_reads", _params, socket),
    do: {:noreply, assign(socket, reads?: not socket.assigns.reads?, page: 1)}

  def handle_event("tools_page", %{"to" => to}, socket) do
    page = to |> Integer.parse() |> elem_or(1)
    {:noreply, assign(socket, :page, page)}
  end

  def handle_event("tools_toggle", %{"tool" => name}, socket) do
    picked = socket.assigns.picked

    new =
      case name in picked do
        true -> List.delete(picked, name)
        false -> picked ++ [name]
      end

    {:noreply, put_picks(socket, new)}
  end

  def handle_event("tools_drop", %{"tool" => name}, socket),
    do: {:noreply, put_picks(socket, List.delete(socket.assigns.picked, name))}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp elem_or({number, ""}, _default) when number > 0, do: number
  defp elem_or(_parsed, default), do: default

  defp put_picks(socket, picked) do
    _sent = MishkaGervaz.Form.Web.Live.put_values(socket.assigns.form_id, %{tools: picked})
    assign(socket, :picked, picked)
  end

  @doc """
  The tools of `offer` that `text` finds (every word in the name or in what it does), of `source`
  when given, only the reads when `reads?`: the list the picker pages through. No query.
  """
  @spec found([Tools.t()], String.t(), String.t() | nil, boolean()) :: [Tools.t()]
  def found(offer, text, source, reads?) do
    words = text |> String.downcase() |> String.split(~r/\s+/u, trim: true)

    Enum.filter(offer, fn tool ->
      (is_nil(source) or tool.source == source) and (not reads? or tool.risk == :read) and
        matches?(tool, words)
    end)
  end

  # The tools open to anyone, by name, from the catalogue in memory.
  defp open_only(offer) do
    open = for %{open_to: :anyone, name: name} <- Catalog.tools(), into: MapSet.new(), do: name
    Enum.filter(offer, &MapSet.member?(open, &1.name))
  end

  defp matches?(_tool, []), do: true

  defp matches?(tool, words) do
    text = String.downcase(tool.name <> " " <> (tool.summary || ""))
    Enum.all?(words, &String.contains?(text, &1))
  end

  @impl Phoenix.LiveComponent
  def render(assigns) do
    offer = if assigns.open?, do: open_only(assigns.offer), else: assigns.offer
    found = found(offer, assigns.q, assigns.source, assigns.reads?)
    pages = max(div(length(found) + @page - 1, @page), 1)
    page = min(assigns.page, pages)
    shown = found |> Enum.drop((page - 1) * @page) |> Enum.take(@page)

    assigns =
      assigns
      |> assign(:found, length(found))
      |> assign(:shown, shown)
      |> assign(:pages, pages)
      |> assign(:shown_page, page)
      |> assign(:first, (page - 1) * @page + 1)
      |> assign(:sources, sources(offer))
      |> assign(:listed, length(offer))
      |> assign(:summaries, Map.new(assigns.offer, &{&1.name, &1}))
      |> assign(:searching_id, assigns.id <> "-searching")

    ~H"""
    <div
      id={@id}
      class="overflow-hidden rounded-xl border border-[#ecebe6] bg-white"
      data-testid="tools-pick"
    >
      <div id={@id <> "-values"} class="hidden" data-testid="tools-pick-values">
        <input type="hidden" id={@searching_id} name="tools_searching" value="" />
        <input type="hidden" name={@name <> "[]"} value="" />
        <input :for={name <- @picked} type="hidden" name={@name <> "[]"} value={name} />
      </div>

      <div
        :if={is_nil(@site_id)}
        class="px-4 py-6 text-center text-[12.5px] font-medium text-[#6f6d68]"
        data-testid="tools-pick-no-site"
      >
        {gettext("Pick the site first: its tools are listed here.")}
      </div>

      <div :if={@site_id} class="flex flex-col gap-2.5 border-b border-[#f0efea] p-3">
        <p
          :if={@open?}
          class="m-0 rounded-[9px] bg-[#fdf3dc] px-3 py-2 text-[11.5px] font-semibold text-[#8a5a00]"
          data-testid="tools-pick-open-only"
        >
          {gettext(
            "Only the tools their extension opened to anyone are listed: reads of what the site's public pages show."
          )}
        </p>
        <div class="flex items-center gap-2">
          <label class="flex h-10 min-w-0 flex-auto items-center gap-2 rounded-[11px] border border-[#ecebe6] bg-white px-3">
            <Components.glyph name="search" size={14} />
            <span class="sr-only">{gettext("Search the tools")}</span>
            <input
              type="search"
              name="tools_q"
              value={@q}
              autocomplete="off"
              placeholder={gettext("Search by name or by what it does")}
              phx-change="tools_search"
              phx-target={@myself}
              phx-debounce="200"
              phx-focus={JS.set_attribute({"value", "1"}, to: "#" <> @searching_id)}
              phx-blur={JS.set_attribute({"value", ""}, to: "#" <> @searching_id)}
              class="min-w-0 flex-auto border-0 bg-transparent p-0 text-[13px] font-medium text-[#17161a] outline-none focus:ring-0"
              data-testid="tools-pick-search"
            />
          </label>
          <button
            type="button"
            phx-click="tools_reads"
            phx-target={@myself}
            aria-pressed={to_string(@reads?)}
            class={[
              "mk-b2 h-10 flex-none cursor-pointer rounded-[11px] border px-3 text-[12.5px] font-bold",
              (@reads? && "border-[#c9c6f5] bg-[#f2f1fc] text-[#4f4bcc]") ||
                "border-[#ecebe6] bg-white text-[#3a382f]"
            ]}
            data-testid="tools-pick-reads"
          >
            {gettext("Only reads")}
          </button>
        </div>
        <div
          class="flex flex-wrap gap-1.5"
          role="group"
          aria-label={gettext("Where the tools come from")}
        >
          <button
            type="button"
            phx-click="tools_source"
            phx-value-source=""
            phx-target={@myself}
            aria-pressed={to_string(is_nil(@source))}
            class={chip_class(is_nil(@source))}
            data-testid="tools-pick-source"
            data-source=""
          >
            {gettext("All")} <span class="text-[10.5px] opacity-70">{@listed}</span>
          </button>
          <button
            :for={{source, count} <- @sources}
            type="button"
            phx-click="tools_source"
            phx-value-source={source}
            phx-target={@myself}
            aria-pressed={to_string(@source == source)}
            class={chip_class(@source == source)}
            data-testid="tools-pick-source"
            data-source={source}
          >
            {Map.get(@names, source, source)}
            <span class="text-[10.5px] opacity-70">{count}</span>
          </button>
        </div>
      </div>

      <div :if={@site_id} id={@id <> "-list"} role="group" data-testid="tools-pick-list">
        <button
          :for={tool <- @shown}
          :key={tool.name}
          id={row_id(@id, tool.name)}
          type="button"
          role="checkbox"
          aria-checked={to_string(tool.name in @picked)}
          phx-click="tools_toggle"
          phx-value-tool={tool.name}
          phx-target={@myself}
          class="mk-row flex w-full cursor-pointer items-start gap-3 border-0 border-b border-[#f4f3ef] bg-transparent px-3 py-2.5 text-left"
          title={tool.summary}
          data-testid="tools-pick-row"
          data-tool={tool.name}
        >
          <span class={[
            "mt-0.5 flex h-[18px] w-[18px] flex-none items-center justify-center rounded-[5px] border",
            (tool.name in @picked && "border-[#4f4bcc] bg-[#4f4bcc] text-white") ||
              "border-[#cfcdc6] bg-white"
          ]}>
            <Components.glyph :if={tool.name in @picked} name="check" size={12} />
          </span>
          <span class="min-w-0 flex-auto">
            <span class={[
              Components.mono_font(),
              "block text-[12.5px] font-semibold text-[#17161a] [overflow-wrap:anywhere]"
            ]}>
              {tool.name}
            </span>
            <span :if={tool.summary} class="line-clamp-2 text-[11.5px] font-medium text-[#6f6d68]">
              {tool.summary}
            </span>
          </span>
          <span
            :if={tool.source}
            class="flex-none rounded-[7px] bg-[#f2f1ec] px-2 py-0.5 text-[11px] font-bold whitespace-nowrap text-[#5c5a54] max-[900px]:hidden"
          >
            {Map.get(@names, tool.source, tool.source)}
          </span>
          <span class={[
            "flex-none rounded-[7px] px-2 py-0.5 text-[11px] font-bold whitespace-nowrap",
            tool.risk |> Page.risk_pill() |> elem(1)
          ]}>
            {Tools.risk_name(tool.risk)}
          </span>
        </button>
        <div
          :if={@shown == []}
          class="px-4 py-6 text-center text-[12.5px] font-medium text-[#6f6d68]"
          data-testid="tools-pick-empty"
        >
          {(@offer == [] && gettext("This site has no tool yet.")) ||
            gettext("No tool matches. Try another word or source.")}
        </div>
      </div>

      <div
        :if={@site_id != nil and @found > 0}
        class="flex items-center gap-2 border-t border-[#f0efea] bg-[#faf9f6] px-3 py-2"
      >
        <span class={[Components.mono_font(), "flex-auto text-[11.5px] text-[#6f6d68]"]}>
          {gettext("{$first} to {$last} of {$count}",
            first: @first,
            last: @first + length(@shown) - 1,
            count: @found
          )}
        </span>
        <button
          type="button"
          phx-click="tools_page"
          phx-value-to={@shown_page - 1}
          phx-target={@myself}
          disabled={@shown_page <= 1}
          class="mk-b2 h-8 cursor-pointer rounded-[9px] border border-[#ecebe6] bg-white px-3 text-xs font-bold text-[#3a382f] disabled:cursor-default disabled:opacity-50"
          data-testid="tools-pick-back"
        >
          {gettext("Back")}
        </button>
        <span class="text-xs font-semibold text-[#3a382f]" data-testid="tools-pick-page">
          {gettext("Page {$page} of {$pages}", page: @shown_page, pages: @pages)}
        </span>
        <button
          type="button"
          phx-click="tools_page"
          phx-value-to={@shown_page + 1}
          phx-target={@myself}
          disabled={@shown_page >= @pages}
          class="mk-b2 h-8 cursor-pointer rounded-[9px] border border-[#ecebe6] bg-white px-3 text-xs font-bold text-[#3a382f] disabled:cursor-default disabled:opacity-50"
          data-testid="tools-pick-next"
        >
          {gettext("Next")}
        </button>
      </div>

      <div class="border-t border-[#f0efea] px-3 py-2.5" data-testid="tools-pick-picked">
        <div class="text-[12.5px] font-bold text-[#17161a]" data-testid="tools-pick-count">
          {gettext(
            ".input {$count :number}\n.match $count\none {{1 picked}}\n* {{{$count} picked}}",
            count: length(@picked)
          )}
        </div>
        <div :if={@picked == []} class="mt-0.5 text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("No tool picked yet. Press one to add it.")}
        </div>
        <div :if={@picked != []} class="mt-2 flex flex-wrap gap-1.5">
          <button
            :for={name <- @picked}
            type="button"
            phx-click="tools_drop"
            phx-value-tool={name}
            phx-target={@myself}
            aria-label={gettext("Drop {$tool}", tool: name)}
            title={(@summaries[name] && @summaries[name].summary) || name}
            class={[
              Components.mono_font(),
              "mk-b2 inline-flex cursor-pointer items-center gap-1.5 rounded-[8px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-1 text-[11.5px] font-semibold text-[#3a382f]"
            ]}
            data-testid="tools-pick-drop"
          >
            {name}
            <Components.glyph name="x" size={11} />
          </button>
        </div>
      </div>
    </div>
    """
  end

  # A row's DOM id, the same for a tool on every render, so a tick patches its row in place and
  # the row under the pointer stays the tool it was.
  defp row_id(id, name), do: id <> "-row-" <> Base.url_encode64(name, padding: false)

  defp sources(offer) do
    offer
    |> Enum.frequencies_by(& &1.source)
    |> Map.delete(nil)
    |> Enum.sort()
  end

  defp chip_class(true),
    do:
      "mk-b2 inline-flex cursor-pointer items-center gap-1 rounded-[8px] border border-[#c9c6f5] bg-[#f2f1fc] px-2 py-1 text-[11.5px] font-bold text-[#4f4bcc]"

  defp chip_class(false),
    do:
      "mk-b2 inline-flex cursor-pointer items-center gap-1 rounded-[8px] border border-[#ecebe6] bg-white px-2 py-1 text-[11.5px] font-bold text-[#3a382f]"
end
