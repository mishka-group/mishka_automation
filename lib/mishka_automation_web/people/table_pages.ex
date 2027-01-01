# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.People.TablePages do
  @moduledoc """
  How the People table (`MishkaAutomation.PeopleRow`) counts its people: only a list narrowed by
  words, a project, a site or a kind has a total of its own ("10 of 14 match"), the whole list's is in the
  numbers at the top of the page (`MishkaAutomation.People.Tiles`). A list that ends on the page
  read is counted from its rows, and "Show more" keeps the total, so one count is read when a
  narrowed list starts afresh and holds more than a page, and again after a change moved its rows.
  """

  use MishkaGervaz.Table.Web.DataLoader.PaginationHandler

  alias MishkaAutomation.People.Roster
  alias MishkaAutomationWeb.People.Page

  def load_page(state, query, page, action, tenant) do
    with {page, %{results: rows, more?: more?} = read, reset?, info} <-
           super(state, query, page, action, tenant),
         do: {page, read, reset?, Map.put(info, :total_count, total(state, rows, more?))}
  end

  def load_total(%{has_more?: true} = state, query, action, tenant) do
    case Roster.narrowed?(state.filter_values) do
      true -> {:ok, %{total_count: matched(state), total_pages: nil}}
      false -> super(state, query, action, tenant)
    end
  end

  def load_total(%{shown_ids: %MapSet{} = shown}, _query, _action, _tenant),
    do: {:ok, %{total_count: MapSet.size(shown), total_pages: nil}}

  def load_total(state, query, action, tenant), do: super(state, query, action, tenant)

  defp total(%{loading_type: :more} = state, _rows, _more?), do: state.total_count
  defp total(_state, rows, false), do: length(rows)

  defp total(state, rows, true) do
    case Roster.narrowed?(state.filter_values) do
      true -> matched(state)
      false -> length(rows)
    end
  end

  defp matched(%{current_user: user, filter_values: kept}),
    do: user |> Page.site_id() |> Roster.matched(Map.put(kept, :reader, user))
end
