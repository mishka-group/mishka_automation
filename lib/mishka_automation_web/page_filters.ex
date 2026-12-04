# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PageFilters do
  @moduledoc """
  A mishka_gervaz table's `:relation` filters on a page that owns its address
  (`MishkaCmsCoreWeb.Live.Admin.UrlNames`): a combobox that searches as it is typed and reads one
  page of options at a time, drawn in the page's own filter row.

  The table's template hands its slot `filter_actions` the table (`state`, `static`, `myself`),
  and the page draws a filter of it with `filter/1`:

      <:filter_actions :let={table}>
        <PageFilters.filter table={table} name={:project} testid="workflows-filter-project" />
      </:filter_actions>

  The table names this module its relation filter handler (`events do relation_filter … end`).
  It handles the combobox as gervaz does, then tells the page what was picked:
  `{:page_filter, name, value}`, the filter's name as a string and its value, `nil` once it is
  taken off. The page writes it into its address, and the table reads the address back as the
  filter it already holds, so it reads its rows once.
  """

  use MishkaGervaz.Table.Web.Events.RelationFilterHandler
  use Phoenix.Component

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
end
