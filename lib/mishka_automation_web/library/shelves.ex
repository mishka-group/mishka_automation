# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.Shelves do
  @moduledoc """
  The Step types card of the Library (#192), drawn by `MishkaAutomationWeb.Library.Parts.step_types_card/1`,
  and the pages of it a person opened: the first 4 shelves then "N more categories", and on each
  shelf the first 11 tiles then an "N more" tile (`MishkaAutomationWeb.Library.Page.paged/3`). A
  press loads the next page in place, under what is there, with no query and no change to the
  address: it slices the step types the page already read.

  A change of the risk chip or the words (`risk`, `q`, the page's own state) takes every shelf back
  to its first page. A new read of the step types (a live change) keeps the pages opened.

  The registry is no table, so the card is not a gervaz table: gervaz's groups read a group's next
  page from the resource, start from one flat page of rows rather than a first page of each
  group, cannot page the groups themselves, and tell nothing of a manual read's rows over
  realtime.
  """

  use Phoenix.LiveComponent

  alias MishkaAutomationWeb.Library.Parts

  @impl Phoenix.LiveComponent
  def mount(socket), do: {:ok, assign(socket, shelf_pages: 1, tile_pages: %{}, filter: nil)}

  @impl Phoenix.LiveComponent
  def update(%{risk: risk, q: q} = assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> first_pages({risk, q})

    {:ok, new_socket}
  end

  defp first_pages(%{assigns: %{filter: filter}} = socket, filter), do: socket

  defp first_pages(socket, filter),
    do: assign(socket, filter: filter, shelf_pages: 1, tile_pages: %{})

  @impl Phoenix.LiveComponent
  def handle_event("more_tiles", %{"shelf" => key}, socket) do
    new_socket = update(socket, :tile_pages, &Map.update(&1, key, 2, fn pages -> pages + 1 end))
    {:noreply, new_socket}
  end

  def handle_event("more_shelves", _params, socket),
    do: {:noreply, update(socket, :shelf_pages, &(&1 + 1))}

  @impl Phoenix.LiveComponent
  def render(assigns) do
    ~H"""
    <div class="min-w-0">
      <Parts.step_types_card
        library={@library}
        risk={@risk}
        q={@q}
        shelf_pages={@shelf_pages}
        tile_pages={@tile_pages}
        myself={@myself}
      />
    </div>
    """
  end
end
