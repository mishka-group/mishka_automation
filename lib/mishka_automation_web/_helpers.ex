# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Helpers do
  @moduledoc """
  Small functions the pages and their parts of every area share: a sentence made to run on, a
  site's name, a time of day and `Phoenix.LiveView.JS` run from the server.
  """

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
  A time as hours and minutes (`"09:05"`); a missing time reads as an empty text.

      iex> MishkaAutomationWeb.Helpers.hour_minute(~U[2026-12-09 09:05:30Z])
      "09:05"
      iex> MishkaAutomationWeb.Helpers.hour_minute(nil)
      ""
  """
  @spec hour_minute(DateTime.t() | NaiveDateTime.t() | nil) :: String.t()
  def hour_minute(nil), do: ""
  def hour_minute(at), do: Calendar.strftime(at, "%H:%M")

  @doc """
  Runs `js` in the browser on the element with the id `target`, once this update is drawn, over the
  `gervaz:exec-js` bridge of the admin script: for a move the server decides, such as the focus on
  the reason a save was refused, which also scrolls to it.
  """
  @spec exec_js(Phoenix.LiveView.Socket.t(), String.t(), JS.t()) :: Phoenix.LiveView.Socket.t()
  def exec_js(socket, target, %JS{ops: ops}),
    do:
      Phoenix.LiveView.push_event(socket, "gervaz:exec-js", %{
        target: target,
        js: JSON.encode!(ops)
      })
end
