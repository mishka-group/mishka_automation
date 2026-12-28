# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SettledTest.Part do
  @moduledoc false
  use Phoenix.LiveComponent

  def update(%{left: left}, socket) do
    {:ok, start_async(socket, :read, fn -> left end)}
  end

  def update(assigns, socket), do: {:ok, assign(socket, :id, assigns.id)}

  def handle_async(:read, {:ok, left}, socket) do
    send(self(), {:next, left - 1})
    {:noreply, socket}
  end

  def render(assigns), do: ~H"<i id={@id}></i>"
end

defmodule MishkaAutomationWeb.SettledTest.Chain do
  @moduledoc false
  use Phoenix.LiveView

  alias MishkaAutomationWeb.SettledTest.Part

  def mount(_params, _session, socket), do: {:ok, assign(socket, :left, "nothing asked")}

  def handle_event("ask", %{"links" => links}, socket) do
    send(self(), {:next, links})
    {:noreply, socket}
  end

  def handle_event("ask_for_ever", _params, socket) do
    send(self(), :again)
    {:noreply, socket}
  end

  def handle_info({:next, 0}, socket), do: {:noreply, assign(socket, :left, "done")}

  def handle_info({:next, left}, socket) when rem(left, 2) == 0 do
    {:noreply, start_async(socket, :read, fn -> left end)}
  end

  def handle_info({:next, left}, socket) do
    send_update(Part, id: "part", left: left)
    {:noreply, socket}
  end

  def handle_info(:again, socket) do
    send(self(), :again)
    {:noreply, socket}
  end

  def handle_async(:read, {:ok, left}, socket) do
    send(self(), {:next, left - 1})
    {:noreply, socket}
  end

  def render(assigns) do
    ~H"""
    <p>{@left}</p>
    <.live_component module={Part} id="part" />
    """
  end
end

defmodule MishkaAutomationWeb.SettledTest do
  @moduledoc """
  `MishkaAutomation.Test.Case.settled/1` waits for a chain of messages and reads of any length, in the
  page and in its components, and says so when a page is never done.
  """
  use MishkaAutomation.ConnCase, async: true

  alias MishkaAutomationWeb.SettledTest.Chain

  setup %{conn: conn} do
    {:ok, view, _html} = live_isolated(conn, Chain)
    {:ok, view: view}
  end

  test "a page with nothing to do is done at once", %{view: view} do
    assert settled(view) == view
  end

  test "a chain of reads and updates is waited for to its end", %{view: view} do
    render_click(view, "ask", %{"links" => 30})
    assert view |> settled() |> has_element?("p", "done")
  end

  test "a page that is never done raises, naming it and what waits", %{view: view} do
    render_click(view, "ask_for_ever")
    assert_raise RuntimeError, ~r/Chain.*not done.*assert_receive/s, fn -> settled(view) end
  end
end
