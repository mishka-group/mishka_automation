# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Leave do
  @moduledoc """
  Asks "Discard your changes?" before a page is left by a link while a form of it, drawn in a tab
  or a part with a Save bar, holds changes.

  The page's tabs ask by themselves (`MishkaCmsCoreWeb.Live.Admin.Windows`, "An inline form on a
  tab"); this adds the links off the page (the menu, the crumbs, a link in the text) and the
  browser's Back and Forward. The browser's half is the page editor's own guard, `PbLeaveGuard` of
  mishka_cms_builder: from the first change typed it hands a pressed link to the page as `leaving`
  and holds Back, which it names with `step`; closing or reloading the tab brings the browser's own
  question. This module answers `leaving` with the question of
  `MishkaCmsCoreWeb.Live.Admin.Ask`: Discard opens the link, or takes the held step in the browser's
  history (`pb:leave-step`), and Keep editing stays. A second Back while it is open goes. With no change, or for an address that keeps
  the tab the form is on, it goes at once. A builder whose hook does not know `data-forms` holds the
  links alone, once `guard/1` is armed.

      socket
      |> Windows.attach(inline: ["site-limits"])
      |> Leave.attach()

      <Leave.guard dirty?={Leave.typed?(assigns)} question={@question} />
      <Ask.window question={@question} />

  What counts as a change is what `Windows` counts for its `inline:` forms. A form drawn anew by its
  Discard says that it holds none any more with `forget/1`, and an address that opens another
  record, tab or section forgets them all: their forms are gone. A page whose form may go by itself
  says with `typed?:` whether what is counted is still drawn. A page that opens an address of its own
  from an event of the server, another card of a list, does it with `open/2`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView,
    only: [
      attach_hook: 4,
      navigation_type: 2,
      push_event: 3,
      push_navigate: 2,
      push_patch: 2,
      redirect: 2
    ]

  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}

  @decide :automation_leave
  @place ~w(id slug tab section)
  @part ~w(tab section card)

  @doc """
  Puts the hooks on the page, after `Windows.attach/2`. `typed?:` is a function of the assigns that
  says whether a form drawn on the page holds changes (`Windows.inline_dirty?/1`).
  """
  @spec attach(Phoenix.LiveView.Socket.t(), typed?: (map() -> boolean())) ::
          Phoenix.LiveView.Socket.t()
  def attach(socket, opts \\ []) do
    socket
    |> assign(leave_place: nil, leave_part: %{}, leave_path: nil)
    |> assign(:leave_typed, Keyword.get(opts, :typed?, &Windows.inline_dirty?/1))
    |> assign(:leave_own?, Keyword.has_key?(opts, :typed?))
    |> attach_hook(:automation_leave, :handle_event, &leaving/3)
    |> attach_hook(:automation_leave, :handle_params, &moved/3)
    |> attach_hook(:automation_leave, :handle_info, &decided/2)
  end

  @doc "Whether a form drawn on the page holds changes that leaving it would lose."
  @spec typed?(map()) :: boolean()
  def typed?(%{leave_typed: typed?} = assigns), do: typed?.(assigns)

  @doc "Opens `to`, an address of this page, after its question while a form holds changes."
  @spec open(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def open(socket, to), do: ask_or_go(socket, to, %{"patch" => true})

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
      data-forms="true"
      data-asking={to_string(not is_nil(@question))}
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

  defp moved(params, uri, socket) do
    %{leave_place: place, leave_part: part} = socket.assigns
    now = Map.take(params, @place)
    here = Map.take(params, @part)
    socket = assign(socket, leave_path: URI.parse(uri).path, leave_place: now, leave_part: here)

    case {now, here} do
      {^place, ^part} -> {:cont, socket}
      {^place, _another} -> {:cont, unasked(socket)}
      _elsewhere -> {:cont, socket |> unasked() |> forgotten()}
    end
  end

  # Back pressed over the open question goes: the question about the form that is gone goes with it.
  defp unasked(%{assigns: assigns} = socket) do
    case typed?(assigns) do
      true -> assign(socket, :question, nil)
      false -> socket
    end
  end

  # A page that says itself what is typed knows which form is still drawn.
  defp forgotten(%{assigns: %{leave_own?: true}} = socket), do: socket
  defp forgotten(socket), do: assign(socket, :dirty_inline, MapSet.new())

  # The address comes from the browser, so only a path of this app is opened.
  defp leaving("leaving", %{"to" => "/" <> rest = to} = params, socket) do
    case String.starts_with?(rest, "/") or String.contains?(rest, "\\") do
      true -> {:halt, socket}
      false -> {:halt, later(socket, to, params)}
    end
  end

  defp leaving("leaving", _params, socket), do: {:halt, socket}
  defp leaving(_event, _params, socket), do: {:cont, socket}

  # One message later, after the `{:form_dirty, ...}` of a change that came right before the press.
  defp later(socket, to, params) do
    send(self(), {@decide, to, params})
    socket
  end

  defp decided({@decide, to, params}, socket), do: {:halt, ask_or_go(socket, to, params)}
  defp decided(_message, socket), do: {:cont, socket}

  defp ask_or_go(socket, to, params) do
    case typed?(socket.assigns) and not stays?(socket.assigns, to, params) do
      true ->
        Ask.discard(socket, gettext("What you typed on this page is lost."), &go(&1, to, params))

      false ->
        go(socket, to, params)
    end
  end

  # Another page of a table on the same tab, say: the form stays drawn.
  defp stays?(%{leave_path: path, leave_part: part}, to, %{"patch" => true}) do
    uri = URI.parse(to)
    query = URI.decode_query(uri.query || "")

    uri.path == path and Map.take(query, @part) == part
  end

  defp stays?(_assigns, _to, _params), do: false

  defp go(socket, _to, %{"step" => true}), do: push_event(socket, "pb:leave-step", %{})

  # A page of another `live_session`, the editor's, is a page load.
  defp go(socket, to, params) do
    case {navigation_type(socket, to), params} do
      {:href, _params} -> redirect(socket, to: to)
      {:patch, %{"patch" => true}} -> push_patch(socket, to: to)
      _live -> push_navigate(socket, to: to)
    end
  end
end
