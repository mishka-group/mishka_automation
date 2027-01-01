# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Helpers do
  @moduledoc """
  Small functions the pages and their parts of every area share: a sentence made to run on, a
  site's name, a time of day and `Phoenix.LiveView.JS` run from the server.
  """

  alias MishkaAutomation.SiteClock
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView
  alias Phoenix.LiveView.JS

  @doc """
  The text with its first letter in lower case, to put it inside a longer sentence.

      iex> MishkaAutomationWeb.Helpers.lower_first("Fetch the page")
      "fetch the page"
      iex> MishkaAutomationWeb.Helpers.lower_first("")
      ""
  """
  @spec lower_first(term()) :: term()
  def lower_first(<<first::utf8, rest::binary>>), do: String.downcase(<<first::utf8>>) <> rest
  def lower_first(text), do: text

  @doc """
  The name of the site a loaded record belongs to; `nil` when its site is not loaded or has no name.

      iex> MishkaAutomationWeb.Helpers.site_name(%{site: %{name: "Shop"}})
      "Shop"
      iex> MishkaAutomationWeb.Helpers.site_name(%{site: nil})
      nil
  """
  @spec site_name(term()) :: String.t() | nil
  def site_name(%{site: %{name: name}}) when is_binary(name), do: name
  def site_name(_record), do: nil

  @doc """
  The site's name a table row of the hub carries, only for a reader who sees more than one site
  (`state.current_user.site_id` nil: a master on All sites). A reader on one site knows which site
  it is, so the row keeps its room.

      iex> MishkaAutomationWeb.Helpers.row_site(%{site: %{name: "Shop"}}, %{current_user: %{site_id: nil}})
      "Shop"
      iex> MishkaAutomationWeb.Helpers.row_site(%{site: %{name: "Shop"}}, %{current_user: %{site_id: "a"}})
      nil
  """
  @spec row_site(term(), map()) :: String.t() | nil
  def row_site(record, %{current_user: %{site_id: nil}}), do: site_name(record)
  def row_site(_record, _state), do: nil

  @doc """
  A time as hours and minutes on the clock of the page (`MishkaAutomation.SiteClock`, `"09:05"`); a missing time reads as an empty text.

      iex> MishkaAutomationWeb.Helpers.hour_minute(~U[2026-12-09 09:05:30Z])
      "09:05"
      iex> MishkaAutomationWeb.Helpers.hour_minute(nil)
      ""
  """
  @spec hour_minute(DateTime.t() | NaiveDateTime.t() | nil) :: String.t()
  def hour_minute(at), do: SiteClock.text(at, "%H:%M")

  @doc """
  A date as a page writes it in a sentence, without its year, on the clock of the page: a date, a time
  or either kept as ISO text.

      iex> MishkaAutomationWeb.Helpers.short_day(~U[2026-11-11 09:05:30Z])
      "Nov 11"
      iex> MishkaAutomationWeb.Helpers.short_day("2026-12-09T09:05:30.123456Z")
      "Dec 9"
  """
  @spec short_day(Date.t() | DateTime.t() | String.t()) :: String.t()
  def short_day(kept) when is_binary(kept) do
    case DateTime.from_iso8601(kept) do
      {:ok, at, _offset} -> short_day(at)
      {:error, _a_day} -> kept |> String.slice(0, 10) |> Date.from_iso8601!() |> short_day()
    end
  end

  def short_day(at), do: Localized.date(at, :MMMd)

  @doc """
  Runs `js` in the browser on the element with the id `target`, once this update is drawn, over the
  `gervaz:exec-js` bridge of the admin script: for a move the server decides, such as the focus on
  the reason a save was refused, which also scrolls to it.

  A `JS.push/2` is sent from `target`, and the browser keeps that element as it was until the
  answer comes: name one that holds no stream, or its rows that left meanwhile are drawn again.
  """
  @spec exec_js(Phoenix.LiveView.Socket.t(), String.t(), struct()) :: Phoenix.LiveView.Socket.t()
  def exec_js(socket, target, %JS{ops: ops}),
    do:
      LiveView.push_event(socket, "gervaz:exec-js", %{
        target: target,
        js: JSON.encode!(ops)
      })

  @doc """
  As `exec_js/3`, for a focus that answers a form's submit. When a submit is answered the browser
  gives the focus back to what had it before, and a move that comes with the answer, or right
  behind it, is undone by that. So the browser is asked to say `"after_submit"` first, which it does once the
  answer is drawn, and only then runs `js`. `socket` is the page's or a component's, `target` an
  element of the same one; the page writes no `handle_event` for it.
  """
  @spec after_submit(Phoenix.LiveView.Socket.t(), String.t(), struct()) ::
          Phoenix.LiveView.Socket.t()
  def after_submit(socket, target, %JS{} = js) do
    to = if cid = socket.assigns[:myself], do: [target: cid], else: []

    socket
    |> LiveView.detach_hook(:after_submit, :handle_event)
    |> LiveView.attach_hook(:after_submit, :handle_event, fn
      "after_submit", _params, socket ->
        new_socket = LiveView.detach_hook(socket, :after_submit, :handle_event)
        {:halt, exec_js(new_socket, target, js)}

      _event, _params, socket ->
        {:cont, socket}
    end)
    |> exec_js(target, JS.push("after_submit", to))
  end

  @doc "Gives the focus to the element `id`, which also scrolls to it, once the answer is drawn (`after_submit/3`)."
  @spec focus_after_submit(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def focus_after_submit(socket, id), do: after_submit(socket, id, JS.focus(to: "#" <> id))

  @doc """
  A page's answer to a refused Gervaz form (`{:form_failed, form_id, failure}` of its
  `notify_failed`) whose questions are the keys of a map: gives the focus to the first refused
  question, which the browser scrolls to. The form's own move ends at the map's first question,
  refused or not, so a refused one further down stays out of sight.
  """
  @spec to_refused(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def to_refused(socket, form_id) do
    target = form_id <> "-form-wrapper"
    after_submit(socket, target, JS.focus_first(to: first_refused("#" <> target)))
  end

  # The first refused question in `form`: none is inside it, and none stands before it.
  defp first_refused(form) do
    before = "#{form} :is([data-invalid], :has([data-invalid])) ~ *"

    "#{form} [data-invalid]:not(:has([data-invalid])):not(#{before}, #{before} *)"
  end
end
