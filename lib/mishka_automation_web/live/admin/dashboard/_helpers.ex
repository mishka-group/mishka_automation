# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Helpers do
  @moduledoc """
  Small pure functions the admin pages read their URL parameters with: a choice from a list, an id
  and a search text.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Spend.Page, as: SpendPage

  @doc """
  The value when it is one of the allowed ones, the default when it is not (a changed or typed-in
  URL never gives a page a state it has no view for).

      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.pick("week", ["day", "week"], "day")
      "week"
      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.pick("year", ["day", "week"], "day")
      "day"
  """
  @spec pick(term(), [term()], term()) :: term()
  def pick(value, allowed, default), do: if(value in allowed, do: value, else: default)

  @doc """
  The id a parameter holds, in the form the database keeps; `nil` when it is no id.

      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.uuid("not an id")
      nil
      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.uuid("3F2504E0-4F89-11D3-9A0C-0305E82C3301")
      "3f2504e0-4f89-11d3-9a0c-0305e82c3301"
  """
  @spec uuid(term()) :: String.t() | nil
  def uuid(value) when is_binary(value) do
    case Ecto.UUID.cast(value) do
      {:ok, id} -> id
      :error -> nil
    end
  end

  def uuid(_value), do: nil

  @doc """
  The search text a page keeps: trimmed and cut to 120 characters; `nil` when it is empty or no text.

      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.search_text("  digest ")
      "digest"
      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.search_text("   ")
      nil
  """
  @spec search_text(term()) :: String.t() | nil
  def search_text(text) when is_binary(text) do
    case String.trim(text) do
      "" -> nil
      text -> String.slice(text, 0, 120)
    end
  end

  def search_text(_text), do: nil

  @doc "The line under a month's spend: its limit, or that the person is shown none."
  @spec spend_note(map() | nil) :: String.t()
  def spend_note(%{cap: %Decimal{} = cap}),
    do: gettext("of {$cap} · stops at the limit", cap: SpendPage.money(cap, 0))

  def spend_note(%{cap: nil}), do: gettext("no limit set")
  def spend_note(nil), do: gettext("Not shown for your role")

  @doc "How far the job of the export this page asked for got; another export's word changes nothing."
  @spec progressed(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def progressed(%{assigns: %{writing: %{id: id} = writing}} = socket, %{
        payload: %{id: id, written: written}
      }),
      do: Phoenix.Component.assign(socket, :writing, %{writing | written: written})

  def progressed(socket, _message), do: socket
end
