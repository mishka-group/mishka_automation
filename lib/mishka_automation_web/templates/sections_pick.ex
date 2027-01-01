# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.SectionsPick do
  @moduledoc """
  The whole-section pickers of the New MCP form (ADR 0035): a mishka_gervaz field type of its own
  for `MishkaAutomation.HubMcp`'s `apps` ("Whole extensions"), `tool_groups` ("Whole groups")
  and `servers` ("Whole outside servers"), the field's name saying which. Each draws chips, one
  an extension, a group or an outside server the form's site offers, with how many tools it
  brings in now; a press picks or drops it, and the MCP then holds every tool of it, a tool added
  later too.

  The tools are the catalogue's, in memory (`MishkaAutomation.Hub.Catalog.tools/0`, on the site,
  `on_site/2`, as `viewer` may read of them, `seen_by/2`): no query, however often it draws. A
  chip's count leaves out a master's tools unless the form's "Include master-only tools" is on
  (`master_tools`), as `MishkaAutomation.Hub.Group.holds?/2` does. A site admin is never offered an
  extension off on their site; a master on All sites picks the site first. Over 20 chips, a search
  box and pages of 20 show (long lists are searchable and paged).

  The servers picker reads the site's outside servers that are not removed
  (`MishkaAutomation.HubServer`'s `:live`) once for each site the form picks, when it first
  draws for it, and not again while the form stays open: one query. Its chip is the server's
  name, with the tools it lists now that the site leaves on; a server that lists none yet is
  offered too, since its tools join as it lists them.

  Each pick goes to the form with `MishkaGervaz.Form.Web.Live.put_values/2`, so the form checks it
  at once (`MishkaAutomation.Resources.Validations.HubMcpTools`), and rides in the form as hidden
  `form[apps][]` or `form[tool_groups][]` inputs, so a save carries it. Enter in its search box
  saves nothing: the box sets its own mark while it has the focus (`ToolsPick.search_mark/1`).

  ## Test ids

  `sections-pick` (with `data-field`), `sections-pick-chip` (with `data-value`, `data-count` and
  `aria-pressed`), `sections-pick-search`, `sections-pick-back`, `sections-pick-next`,
  `sections-pick-no-site`, `sections-pick-empty`, `sections-pick-values`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  alias MishkaAutomation.Hub.{Catalog, Servers}
  alias MishkaAutomation.Hub.Page.{Agent, Facts}
  alias MishkaAutomationWeb.{Components, Pickers}
  alias MishkaAutomationWeb.Templates.ToolsPick
  alias MishkaCmsCore.Localized

  @page 20

  ## The field type

  @doc "Draws the picker of the form's `apps`, `tool_groups` or `servers` field: the live component of this module."
  @impl MishkaGervaz.Form.Behaviours.FieldType
  def render(assigns, config) do
    assigns =
      assigns
      |> assign(:field, field_of(config))
      |> assign(:site_id, Pickers.site_id(assigns.state))
      |> assign(:picked, picks(assigns[:value]))
      |> assign(:master_tools?, master_tools?(assigns.state))
      |> assign(:viewer, Map.get(assigns.state, :current_user))
      |> assign(:form_id, assigns.static.id)

    ~H"""
    <.live_component
      module={__MODULE__}
      id={@form_id <> "-sections-pick-" <> Atom.to_string(@field)}
      form_id={@form_id}
      field={@field}
      name={@name}
      site_id={@site_id}
      picked={@picked}
      master_tools?={@master_tools?}
      viewer={@viewer}
    />
    """
  end

  defp field_of(%{name: :tool_groups}), do: :tool_groups
  defp field_of(%{name: :servers}), do: :servers
  defp field_of(_apps), do: :apps

  defp master_tools?(%{form: %Phoenix.HTML.Form{} = form}),
    do: Phoenix.HTML.Form.input_value(form, :master_tools) in [true, "true"]

  defp master_tools?(_state), do: false

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def sanitize(value, _config), do: picks(value)

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def parse_params(value, _config), do: picks(value)

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def validate(value, _config), do: {:ok, value}

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def default_ui, do: %{type: :sections_pick}

  @doc "The picked values of a field value, each a string: a list (of atoms or strings), a map of the inputs' indexes, or nothing."
  @spec picks(term()) :: [String.t()]
  def picks(list) when is_list(list),
    do: list |> Enum.map(&to_string/1) |> Enum.reject(&(&1 == "")) |> Enum.uniq()

  def picks(%{} = map), do: map |> Enum.sort() |> Enum.map(&elem(&1, 1)) |> picks()
  def picks(_none), do: []

  @doc """
  The chips `tools` offer for `field` (`:apps` or `:tool_groups`): each `%{value, label, count}`,
  the most tools first, counting a master's tools only when `master_tools?`. Pure, no query.
  """
  @spec chips([MishkaAutomation.Hub.Tool.t()], :apps | :tool_groups, boolean()) :: [map()]
  def chips(tools, field, master_tools?) do
    tools
    |> Enum.filter(&(master_tools? or &1.open_to != :master))
    |> Enum.group_by(&key_of(&1, field))
    |> Map.delete(nil)
    |> Enum.map(fn {value, held} -> %{value: value, count: length(held), label: nil} end)
    |> labelled(field)
    |> Enum.sort_by(&{-&1.count, &1.label})
  end

  defp key_of(%{app: app}, :apps) when is_atom(app) and not is_nil(app), do: Atom.to_string(app)
  defp key_of(%{group: group}, :tool_groups) when is_binary(group), do: group
  defp key_of(_tool, _field), do: nil

  defp labelled(chips, :tool_groups),
    do: Enum.map(chips, &%{&1 | label: Facts.group_label(&1.value)})

  defp labelled(chips, :apps) do
    labels = chips |> Enum.map(& &1.value) |> Agent.labels()

    Enum.map(chips, fn chip ->
      %{chip | label: Gettext.dgettext(MishkaCmsCore.Gettext, "default", labels[chip.value])}
    end)
  end

  @doc """
  The chips of `servers` (`MishkaAutomation.HubServer` rows of `site_id`) for the `servers`
  field: each `%{value, label, count}`, its id, its name and how many of the tools it lists the
  site leaves on (`MishkaAutomation.Hub.Catalog.on_site/2`), the most tools first. No query.
  """
  @spec server_chips([struct()], String.t()) :: [map()]
  def server_chips(servers, site_id) do
    servers
    |> Enum.map(fn server ->
      count = server |> Servers.hub_tools() |> Catalog.on_site(site_id) |> length()
      %{value: server.id, label: server.name, count: count}
    end)
    |> Enum.sort_by(&{-&1.count, &1.label})
  end

  ## The live component

  @impl Phoenix.LiveComponent
  def mount(socket), do: {:ok, assign(socket, q: "", page: 1)}

  @impl Phoenix.LiveComponent
  def update(assigns, socket) do
    new_socket =
      assign(
        socket,
        Map.take(assigns, [
          :id,
          :form_id,
          :field,
          :name,
          :site_id,
          :picked,
          :master_tools?,
          :viewer
        ])
      )
      |> servers_read()

    {:ok, new_socket}
  end

  # The site's servers, read once for each site the form picks (see the moduledoc).
  defp servers_read(
         %{assigns: %{field: :servers, site_id: site_id, servers_of: site_id}} = socket
       ),
       do: socket

  defp servers_read(%{assigns: %{field: :servers, site_id: site_id}} = socket)
       when is_binary(site_id) do
    servers =
      MishkaAutomation.HubServer
      |> Ash.Query.for_read(:live)
      |> Ash.read!(authorize?: false, tenant: site_id)

    assign(socket, server_chips: server_chips(servers, site_id), servers_of: site_id)
  end

  defp servers_read(socket), do: socket

  @impl Phoenix.LiveComponent
  def handle_event("sections_search", %{"sections_q" => text}, socket),
    do: {:noreply, assign(socket, q: String.slice(text, 0, 100), page: 1)}

  def handle_event("sections_page", %{"to" => to}, socket) do
    page =
      case Integer.parse(to) do
        {number, ""} when number > 0 -> number
        _not_a_page -> 1
      end

    {:noreply, assign(socket, :page, page)}
  end

  def handle_event("sections_toggle", %{"section" => value}, socket) do
    picked = socket.assigns.picked

    new =
      case value in picked do
        true -> List.delete(picked, value)
        false -> picked ++ [value]
      end

    _sent =
      MishkaGervaz.Form.Web.Live.put_values(socket.assigns.form_id, %{socket.assigns.field => new})

    {:noreply, assign(socket, :picked, new)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl Phoenix.LiveComponent
  def render(assigns) do
    chips = shown_chips(assigns)

    found = found(chips, assigns.q)
    pages = max(div(length(found) + @page - 1, @page), 1)
    page = min(assigns.page, pages)

    assigns =
      assign(assigns,
        many?: length(chips) > @page,
        shown: found |> Enum.drop((page - 1) * @page) |> Enum.take(@page),
        pages: pages,
        shown_page: page,
        none?: chips == []
      )

    ~H"""
    <div
      id={@id}
      class="rounded-xl border border-[#ecebe6] bg-white p-3"
      data-testid="sections-pick"
      data-field={@field}
    >
      <div id={@id <> "-values"} class="hidden" data-testid="sections-pick-values">
        <ToolsPick.search_mark id={@id <> "-searching"} />
        <input type="hidden" name={@name <> "[]"} value="" />
        <input :for={value <- @picked} type="hidden" name={@name <> "[]"} value={value} />
      </div>
      <p
        :if={is_nil(@site_id)}
        class="m-0 text-center text-[12.5px] font-medium text-[#6f6d68]"
        data-testid="sections-pick-no-site"
      >
        {gettext("Pick the site first: its extensions, groups and servers are listed here.")}
      </p>
      <label
        :if={@site_id && @many?}
        class="mb-2.5 flex h-10 items-center gap-2 rounded-[11px] border border-[#ecebe6] bg-white px-3"
      >
        <Components.glyph name="search" size={14} />
        <span class="sr-only">{gettext("Search")}</span>
        <input
          type="search"
          name="sections_q"
          value={@q}
          autocomplete="off"
          placeholder={gettext("Search by name")}
          phx-change="sections_search"
          phx-target={@myself}
          phx-debounce="200"
          phx-focus={ToolsPick.search_focus(@id <> "-searching")}
          phx-blur={ToolsPick.search_blur(@id <> "-searching")}
          class="min-w-0 flex-auto border-0 bg-transparent p-0 text-[13px] font-medium text-[#17161a] outline-none focus:ring-0"
          data-testid="sections-pick-search"
        />
      </label>
      <div :if={@site_id} class="flex flex-wrap gap-1.5" role="group">
        <button
          :for={chip <- @shown}
          type="button"
          phx-click="sections_toggle"
          phx-value-section={chip.value}
          phx-target={@myself}
          aria-pressed={to_string(chip.value in @picked)}
          class={ToolsPick.chip_class(chip.value in @picked)}
          data-testid="sections-pick-chip"
          data-value={chip.value}
          data-count={chip.count}
        >
          <Components.glyph :if={chip.value in @picked} name="check" size={11} />
          {chip.label}
          <span class="text-[10.5px] opacity-70">{Localized.number(chip.count)}</span>
        </button>
        <span
          :if={@none?}
          class="text-[12.5px] font-medium text-[#6f6d68]"
          data-testid="sections-pick-empty"
        >
          {gettext("This site has none yet.")}
        </span>
      </div>
      <div :if={@site_id && @pages > 1} class="mt-2.5 flex items-center justify-end gap-2">
        <button
          type="button"
          phx-click="sections_page"
          phx-value-to={@shown_page - 1}
          phx-target={@myself}
          disabled={@shown_page <= 1}
          class="mk-b2 h-8 cursor-pointer rounded-[9px] border border-[#ecebe6] bg-white px-3 text-xs font-bold text-[#3a382f] disabled:cursor-default disabled:opacity-50"
          data-testid="sections-pick-back"
        >
          {gettext("Back")}
        </button>
        <span class="text-xs font-semibold text-[#3a382f]">
          {gettext("Page {$page} of {$pages}", page: @shown_page, pages: @pages)}
        </span>
        <button
          type="button"
          phx-click="sections_page"
          phx-value-to={@shown_page + 1}
          phx-target={@myself}
          disabled={@shown_page >= @pages}
          class="mk-b2 h-8 cursor-pointer rounded-[9px] border border-[#ecebe6] bg-white px-3 text-xs font-bold text-[#3a382f] disabled:cursor-default disabled:opacity-50"
          data-testid="sections-pick-next"
        >
          {gettext("Next")}
        </button>
      </div>
    </div>
    """
  end

  defp shown_chips(%{site_id: nil}), do: []
  defp shown_chips(%{field: :servers} = assigns), do: Map.get(assigns, :server_chips, [])

  defp shown_chips(assigns) do
    Catalog.tools()
    |> Catalog.on_site(assigns.site_id)
    |> Catalog.seen_by(assigns.viewer)
    |> chips(assigns.field, assigns.master_tools?)
  end

  defp found(chips, ""), do: chips

  defp found(chips, text) do
    words = text |> String.downcase() |> String.split(~r/\s+/u, trim: true)

    Enum.filter(chips, fn chip ->
      haystack = String.downcase(chip.label <> " " <> chip.value)
      Enum.all?(words, &String.contains?(haystack, &1))
    end)
  end
end
