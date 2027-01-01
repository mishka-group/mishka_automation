# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.VersionPages do
  @moduledoc """
  How the versions table (`MishkaAutomation.Resources.Fragments.VersionTable`) pages its view
  `:cards`, the Versions tab of a workflow's page: six at a time, and "Show older versions" adds
  the next six. The table itself, in the builder, keeps its numbered pages.
  """

  use MishkaGervaz.Table.Web.DataLoader.PaginationHandler

  @cards 6

  def load_page(%{static: %{view: :cards}} = state, query, page, action, tenant),
    do: super(%{state | current_page_size: @cards}, query, page, action, tenant)

  def load_page(state, query, page, action, tenant),
    do: super(state, query, page, action, tenant)

  def get_pagination_type(%{static: %{view: :cards}}), do: :load_more
  def get_pagination_type(state), do: super(state)
end
