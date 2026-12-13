# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Helpers do
  @moduledoc """
  Small pure functions the pages and their parts of every area share: a sentence made to run on, a
  site's name and a time of day.
  """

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
  The scheme, host and port of a page's address, with no default port: what a hub address is
  built on.

      iex> MishkaAutomationWeb.Helpers.origin(URI.parse("https://shop.example/admin?x=1"))
      "https://shop.example"
      iex> MishkaAutomationWeb.Helpers.origin(URI.parse("http://localhost:4030/admin"))
      "http://localhost:4030"
  """
  @spec origin(URI.t()) :: String.t()
  def origin(%URI{scheme: scheme, host: host, port: port}) do
    case {scheme, port} do
      {"http", 80} -> "http://#{host}"
      {"https", 443} -> "https://#{host}"
      {scheme, nil} -> "#{scheme}://#{host}"
      {scheme, port} -> "#{scheme}://#{host}:#{port}"
    end
  end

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
end
