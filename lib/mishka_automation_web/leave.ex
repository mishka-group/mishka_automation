# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Leave do
  @moduledoc """
  Asks "Discard your changes?" before a page is left by a link while a form of it, drawn in a tab
  or a part with a Save bar, holds changes.

  The page's tabs ask by themselves (`MishkaCmsCoreWeb.Live.Admin.Windows`, "An inline form on a
  tab"); this adds the links off the page: the menu, the crumbs, a link in the text. The browser's
  half is the page editor's own guard, `PbLeaveGuard` of mishka_cms_builder: while `guard/1` is
  armed it hands a pressed link to the page as `leaving`, and closing or reloading the tab brings
  the browser's own question. This module answers `leaving` with the question of
  `MishkaCmsCoreWeb.Live.Admin.Ask`: Discard opens the link, Keep editing stays.

      socket
      |> Windows.attach(inline: ["site-limits"])
      |> Leave.attach()

      <Leave.guard dirty?={Windows.inline_dirty?(assigns)} question={@question} />
      <Ask.window question={@question} />

  What counts as a change is what `Windows` counts for its `inline:` forms. A form drawn anew by its
  Discard says that it holds none any more with `forget/1`, and an address that opens another
  record, tab or section forgets them all: their forms are gone.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView,
    only: [attach_hook: 4, navigation_type: 2, push_navigate: 2, redirect: 2]

  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}

  @place ~w(id slug tab section)

  @doc "Puts the hooks on the page, after `Windows.attach/2`."
  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket) do
    socket
    |> assign(:leave_place, nil)
    |> attach_hook(:automation_leave, :handle_event, &leaving/3)
    |> attach_hook(:automation_leave, :handle_params, &moved/3)
  end

  @doc """
  The browser's guard, armed while a form of the page holds changes and no question is open. Draw it
  once in the page. The open question has asked already, so the page load its Discard starts brings
  no second one of the browser.
  """
  attr(:dirty?, :boolean, required: true)
  attr(:question, :any, default: nil, doc: "the page's `@question`")

  @spec guard(map()) :: Phoenix.LiveView.Rendered.t()
  def guard(assigns) do
    ~H"""
    <span
      id="automation-leave-guard"
      phx-hook="PbLeaveGuard"
      data-armed={to_string(@dirty? and is_nil(@question))}
      data-testid="leave-guard"
      hidden
    ></span>
    """
  end

  @doc """
  Tells the page that the form `form_id` of one of its parts holds no changes any more, as gervaz
  does for a form that is still drawn.
  """
  @spec forget(String.t()) :: :ok
  def forget(form_id) when is_binary(form_id) do
    send(self(), {:form_dirty, form_id, false})
    :ok
  end

  defp moved(params, _uri, socket) do
    case Map.take(params, @place) do
      place when place == socket.assigns.leave_place -> {:cont, socket}
      place -> {:cont, assign(socket, leave_place: place, dirty_inline: MapSet.new())}
    end
  end

  # The address comes from the browser, so only a path of this app is opened.
  defp leaving("leaving", %{"to" => "/" <> rest = to}, socket) do
    case String.starts_with?(rest, "/") or String.contains?(rest, "\\") do
      true -> {:halt, socket}
      false -> {:halt, ask_or_go(socket, to)}
    end
  end

  defp leaving("leaving", _params, socket), do: {:halt, socket}
  defp leaving(_event, _params, socket), do: {:cont, socket}

  defp ask_or_go(socket, to) do
    case Windows.inline_dirty?(socket.assigns) do
      true -> Ask.discard(socket, gettext("What you typed on this page is lost."), &go(&1, to))
      false -> go(socket, to)
    end
  end

  # A page of another `live_session`, the editor's, is a page load.
  defp go(socket, to) do
    case navigation_type(socket, to) do
      :href -> redirect(socket, to: to)
      _live -> push_navigate(socket, to: to)
    end
  end
end
