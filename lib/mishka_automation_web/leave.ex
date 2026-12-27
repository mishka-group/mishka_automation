# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Leave do
  @moduledoc """
  Asks "Discard your changes?" before a page is left while a form of it holds changes: one drawn in
  a tab or a part with a Save bar, or one in an open window or drawer.

  The page's tabs, and the close button and Escape of its windows, ask by themselves
  (`MishkaCmsCoreWeb.Live.Admin.Windows`); this adds the links off the page (the menu, the crumbs, a
  link in the text) and the browser's Back and Forward. The browser's half is the page editor's own
  guard, `PbLeaveGuard` of mishka_cms_builder: from the first change typed it hands a pressed link to
  the page as `leaving` and holds Back, which it names with `step`; closing or reloading the tab
  brings the browser's own question. This module answers `leaving` with the question of
  `MishkaCmsCoreWeb.Live.Admin.Ask`, worded as the window's own when the changes are in a window:
  Discard closes the window, then opens the link or takes the held step in the browser's history
  (`pb:leave-step`), and Keep editing stays, with the window open. A second Back while it is open
  goes. With no change, or for an address that keeps the tab the form is on, it goes at once. A
  builder whose hook does not know `data-forms` holds the links alone, once `guard/1` is armed.

      socket
      |> Windows.attach(inline: ["site-limits"])
      |> Leave.attach()

      <Leave.guard dirty?={Leave.typed?(assigns)} question={@question} />
      <Ask.window question={@question} />

  What counts as a change is what `Windows` counts: its `inline:` forms, and the forms in its windows
  while one is open. Pickers and try-out forms are left out, mounted without `notify_dirty`: nothing is
  lost there that a click does not bring back. A form drawn anew by its Discard says that it holds none
  any more with `forget/1`, and an address that opens another record, tab or section forgets the inline
  ones: their forms are gone. A page whose form may go by itself says with `typed?:` whether what is
  counted is still drawn, and one whose address opens a window names that parameter in `part:`. A page
  that opens an address of its own from an event of the server, another card of a list, does it with
  `open/2`; a page load after a save goes through `let_go/1`.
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

  alias Phoenix.LiveView.JS

  @decide :automation_leave
  @guard "automation-leave-guard"
  @place ~w(id slug tab section)
  @part ~w(tab section card)

  @doc """
  Puts the hooks on the page, after `Windows.attach/2`. `opts`:

    * `:typed?` - a function of the assigns that says whether a form drawn on the page, outside a
      window, holds changes (`Windows.inline_dirty?/1`)
    * `:part` - the parameters of the address, besides `tab`, `section` and `card`, whose change
      takes a form or a window away (`[]`)
    * `:discarded` - a function of the socket that drops what the page itself keeps of what was
      typed, run by Discard before it closes the window and goes (none)
  """
  @spec attach(Phoenix.LiveView.Socket.t(),
          typed?: (map() -> boolean()),
          part: [String.t()],
          discarded: (Phoenix.LiveView.Socket.t() -> Phoenix.LiveView.Socket.t())
        ) :: Phoenix.LiveView.Socket.t()
  def attach(socket, opts \\ []) do
    socket
    |> assign(leave_place: nil, leave_part: %{}, leave_path: nil)
    |> assign(:leave_typed, Keyword.get(opts, :typed?, &Windows.inline_dirty?/1))
    |> assign(:leave_own?, Keyword.has_key?(opts, :typed?))
    |> assign(:leave_names, @part ++ Keyword.get(opts, :part, []))
    |> assign(:leave_discarded, Keyword.get(opts, :discarded, &Function.identity/1))
    |> attach_hook(:automation_leave, :handle_event, &leaving/3)
    |> attach_hook(:automation_leave, :handle_params, &moved/3)
    |> attach_hook(:automation_leave, :handle_info, &decided/2)
  end

  @doc "Whether a form of the page, or of a window open on it, holds changes leaving would lose."
  @spec typed?(map()) :: boolean()
  def typed?(assigns), do: drawn_typed?(assigns) or window_typed?(assigns)

  defp drawn_typed?(%{leave_typed: typed?} = assigns), do: typed?.(assigns)

  defp window_typed?(%{open_windows: open} = assigns), do: open != [] and Windows.dirty?(assigns)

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

  attr(:back?, :boolean,
    default: true,
    doc:
      "whether Back and Forward are held too; false holds the links alone, for a form whose address opens it again as it was typed"
  )

  @spec guard(map()) :: Phoenix.LiveView.Rendered.t()
  def guard(assigns) do
    assigns = assign(assigns, :id, @guard)

    ~H"""
    <span
      id={@id}
      phx-hook="PbLeaveGuard"
      data-armed={to_string(@dirty? and is_nil(@question))}
      data-forms={to_string(@back?)}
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

  @doc """
  Lets the page go with no question of the browser, before a `redirect/2` that follows a save: the
  guard may still be armed in the browser, where the save is not drawn yet.
  """
  @spec let_go(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def let_go(socket) do
    js = JS.set_attribute({"data-armed", "false"}, to: "##{@guard}")
    push_event(socket, "gervaz:exec-js", %{target: @guard, js: JSON.encode!(js.ops)})
  end

  defp moved(params, uri, socket) do
    %{leave_place: place, leave_part: part, leave_names: names} = socket.assigns
    now = Map.take(params, @place)
    here = Map.take(params, names)
    socket = assign(socket, leave_path: URI.parse(uri).path, leave_place: now, leave_part: here)

    case {now, here} do
      {^place, ^part} -> {:cont, socket}
      {^place, _another} -> {:cont, unasked(socket)}
      _elsewhere -> {:cont, socket |> unasked() |> forgotten()}
    end
  end

  # Back pressed over the open question goes: the question about the form that is gone goes with it.
  defp unasked(%{assigns: assigns} = socket) do
    case typed?(assigns) and assigns.question != nil do
      true -> socket |> assign(:question, nil) |> put_away()
      false -> socket
    end
  end

  # The windows that hold changes, closed as their own Discard closes them.
  defp put_away(%{assigns: assigns} = socket) do
    case window_typed?(assigns) do
      true ->
        Enum.reduce(
          assigns.open_windows,
          assigns.leave_discarded.(socket),
          &Windows.discard(&2, &1)
        )

      false ->
        socket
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
        Ask.discard(socket, lost(socket.assigns), &(&1 |> discarded() |> go(to, params)))

      false ->
        go(socket, to, params)
    end
  end

  defp discarded(%{assigns: assigns} = socket) do
    case window_typed?(assigns) do
      true -> put_away(socket)
      false -> assigns.leave_discarded.(socket)
    end
  end

  defp lost(assigns) do
    case drawn_typed?(assigns) do
      true -> gettext("What you typed on this page is lost.")
      false -> gettext("What you typed in this window is lost.")
    end
  end

  # Another page of a table on the same tab, say: the form stays drawn.
  defp stays?(%{leave_path: path, leave_part: part, leave_names: names}, to, %{"patch" => true}) do
    uri = URI.parse(to)
    query = URI.decode_query(uri.query || "")

    uri.path == path and Map.take(query, names) == part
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
