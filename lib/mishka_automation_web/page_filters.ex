# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PageFilters do
  @moduledoc """
  A mishka_gervaz table's filters on a page that owns its address
  (`MishkaCmsCoreWeb.Live.Admin.UrlNames`), drawn in the page's own filter row: a `:relation`
  filter is a combobox that searches as it is typed and reads one page of options at a time, a
  `:text` filter is a search box and a `:select` filter is a list of choices.

  The table's template hands its slot `filter_actions` the table (`state`, `static`, `myself`),
  and the page draws a filter of it with `filter/1`:

      <:filter_actions :let={table}>
        <PageFilters.form id="workflows-filters-form">
          <PageFilters.filter table={table} name={:q} testid="workflows-filter-q" />
          <PageFilters.filter table={table} name={:project} testid="workflows-filter-project" />
        </PageFilters.form>
      </:filter_actions>

  The page owns its address, so a `:text` or `:select` filter is not the table's `"filter"` event:
  that event reads every filter of the table from its form and drops the value of one the form does
  not draw, such as the page's state tabs, and a filter hidden from it (`visible false`) is no
  longer counted. The `form/1` sends the page its own `"filter"` event instead, with the values
  of the filters it holds, and the page writes them into its address.

  The table names this module its relation filter handler (`events do relation_filter … end`).
  It handles the combobox as gervaz does, then tells the page what was picked:
  `{:page_filter, name, value}`, the filter's name as a string and its value, `nil` once it is
  taken off. The page writes it into its address, and the table reads the address back as the
  filter it already holds, so it reads its rows once.
  """

  use MishkaGervaz.Table.Web.Events.RelationFilterHandler
  use Phoenix.Component

  alias MishkaAutomationWeb.UIAdapter
  alias MishkaGervaz.Table.Templates.Shared

  @impl true
  def handle(action, params, state, socket) when action in ["select", "clear"] do
    {:noreply, new_socket} = super(action, params, state, socket)

    with name when is_binary(name) <- params["filter"],
         %{name: filter} <- Enum.find(state.static.filters, &(to_string(&1.name) == name)) do
      value = Map.get(new_socket.assigns.table_state.filter_values, filter)
      send(self(), {:page_filter, name, value})
    end

    {:noreply, new_socket}
  end

  def handle(action, params, state, socket), do: super(action, params, state, socket)

  @doc """
  The changes to the page's address that `form/1` sent: the values of the filters in `names` (the
  field names as strings), a search text without the spaces around it.
  """
  @spec changes(map(), [String.t()]) :: %{String.t() => String.t()}
  def changes(params, names) do
    for {name, value} <- Map.take(params, names), is_binary(value), into: %{} do
      {name, String.trim(value)}
    end
  end

  @doc """
  The form that holds the `:text` and `:select` filters the page draws: a change or an Enter sends
  the page its `"filter"` event with their values (the filter's name as the field's name). It
  takes no space of its own (`display: contents`).
  """
  attr(:id, :string, required: true)
  attr(:class, :string, default: "contents")
  slot(:inner_block, required: true)

  def form(assigns) do
    ~H"""
    <form id={@id} phx-change="filter" phx-submit="filter" class={@class} role="search">
      {render_slot(@inner_block)}
    </form>
    """
  end

  @doc """
  A search box drawn by the table's UI adapter (`MishkaAutomationWeb.UIAdapter.text_input/1` with
  `search`), the piece a `:text` filter is drawn with, for a page whose list is not a gervaz table
  (the Templates page's cards). Put it in a `form/1`; its text goes to the page's `"filter"` event
  under `name` once the box loses focus or Enter is pressed, or while it is typed with a `debounce`
  in milliseconds, for a search that reads nothing.
  """
  attr(:id, :string, required: true)
  attr(:name, :string, required: true)
  attr(:value, :string, default: nil)
  attr(:placeholder, :string, required: true)
  attr(:class, :string, default: nil)
  attr(:debounce, :string, default: "blur")

  def search(assigns) do
    ~H"""
    <UIAdapter.text_input
      id={@id}
      name={@name}
      value={@value}
      placeholder={@placeholder}
      aria_label={@placeholder}
      class={@class}
      search
      phx-debounce={@debounce}
    />
    """
  end

  @doc """
  The table's filter `name`, drawn as gervaz draws it (`Shared.render_filter/1`): its label and
  its combobox, with the options and the pick the table holds.
  """
  attr(:table, :map,
    required: true,
    doc: "What the template hands its slot: state, static, myself."
  )

  attr(:name, :atom, required: true)
  attr(:testid, :string, default: nil)

  def filter(assigns) do
    %{state: state, static: static} = assigns.table

    filters =
      Shared.merge_relation_filter_state(static.filters, state.relation_filter_state || %{})

    assigns =
      assigns
      |> assign(:filters, filters)
      |> assign(:filter, Enum.find(filters, &(&1.name == assigns.name)))

    ~H"""
    <div :if={@filter} class="contents" data-testid={@testid}>
      <Shared.render_filter
        filter={@filter}
        all_filters={@filters}
        state={@table.state}
        static={@table.static}
        myself={@table.myself}
      />
    </div>
    """
  end

  @doc "The classes of a `site/1` that stands beside a template's own search box: its height, and no label over it."
  @spec beside() :: String.t()
  def beside,
    do:
      "w-[210px] max-[640px]:w-full [&_label]:sr-only [&_input]:h-9 [&_input]:rounded-[11px] [&_input]:border-[#ecebe6] [&_input]:text-[12.5px]"

  @doc """
  The Site filter of a table (`MishkaAutomation.Resources.Fragments.SiteFilter`), for a master on All sites;
  nothing for a reader of one site, whose rows are all of it.
  """
  attr(:table, :map, required: true)
  attr(:testid, :string, default: "site-filter")
  attr(:class, :any, default: nil)

  def site(assigns) do
    ~H"""
    <div :if={is_nil(@table.state.current_user.site_id)} class={@class || "contents"}>
      <.filter table={@table} name={:site} testid={@testid} />
    </div>
    """
  end
end
