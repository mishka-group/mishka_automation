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
  The id a parameter holds, in the form the database keeps; `nil` when it is no id. A name of sixteen
  letters is none either: to Ecto it is the sixteen bytes of one.

      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.uuid("not an id")
      nil
      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.uuid("mail-of-the-shop")
      nil
      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.uuid("3F2504E0-4F89-11D3-9A0C-0305E82C3301")
      "3f2504e0-4f89-11d3-9a0c-0305e82c3301"
  """
  @spec uuid(term()) :: String.t() | nil
  def uuid(value) when is_binary(value) and byte_size(value) != 16 do
    case Ecto.UUID.cast(value) do
      {:ok, id} -> id
      :error -> nil
    end
  end

  def uuid(_value), do: nil

  @nobody "00000000-0000-0000-0000-000000000000"

  @doc """
  The id of the record a parameter names: `nil` when the address leaves it out, and an id nothing has
  when it holds no id (an empty, cut or typed-in one), so the page answers it as a record that is not
  there.

      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.id("not an id")
      "00000000-0000-0000-0000-000000000000"
      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.id(nil)
      nil
  """
  @spec id(term()) :: String.t() | nil
  def id(nil), do: nil
  def id(value), do: uuid(value) || @nobody

  @doc """
  The parameters `names` of an address a page reads: each that is a text (`?q[]=x` is none). One of
  `ids` that holds no id becomes an id nothing has (`id/1`), so a list kept to it is empty and never
  the whole list; an empty one stays, which is no filter.

      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.address(%{"q" => ["x"], "page" => "2"}, ["q", "page"])
      %{"page" => "2"}
      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Helpers.address(%{"project" => "x"}, ["project"], ["project"])
      %{"project" => "00000000-0000-0000-0000-000000000000"}
  """
  @spec address(map(), [String.t()], [String.t()]) :: %{optional(String.t()) => String.t()}
  def address(params, names, ids \\ []) do
    for {name, value} <- Map.take(params, names), is_binary(value), into: %{} do
      case name in ids and value != "" do
        true -> {name, id(value)}
        false -> {name, value}
      end
    end
  end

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
