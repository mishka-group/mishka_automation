# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.TablePages do
  @moduledoc """
  How the Runs list (#29) pages its rows, mishka_gervaz's pagination with one change: the first
  page is the table's `page_size` (14) and each "Load older runs" adds 8 (`more/0`). Load more
  reads after the rows the view shows, so only the size of a later page changes here.
  """

  use MishkaGervaz.Table.Web.DataLoader.PaginationHandler

  @more 8

  @doc "How many rows each \"Load older runs\" adds."
  @spec more() :: pos_integer()
  def more, do: @more

  def build_page_opts(1, page_size, _pagination_type, count?),
    do: counted([offset: 0, limit: page_size], count?)

  def build_page_opts(page, page_size, _pagination_type, count?),
    do: counted([offset: page_size + (page - 2) * @more, limit: @more], count?)

  defp counted(opts, true), do: Keyword.put(opts, :count, true)
  defp counted(opts, false), do: opts
end
