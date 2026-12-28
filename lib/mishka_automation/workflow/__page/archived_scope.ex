# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.ArchivedScope do
  @moduledoc """
  Which read the Workflows list (#28) takes for its `scope` filter: the archived ones have their
  own (`:archived` for one site, `:master_archived` for a master on All sites), as every other read
  of the list leaves them out (`AshArchival`). It is the table's `data_loader` `tenant`.

  `count/2` is the number on Archived, under the list's search and its other filters: one read.
  """

  use MishkaGervaz.Table.Web.DataLoader.TenantResolver

  alias MishkaAutomation.Workflow
  alias MishkaGervaz.Table.Web.DataLoader.QueryBuilder

  def get_read_action(%{filter_values: %{scope: "archived"}, master_user?: master?}),
    do: archived(master?)

  def get_read_action(state), do: super(state)

  @doc "How many archived workflows the filters of `context` find, for `context`'s reader."
  @spec count(Ash.Query.t(), map()) :: %{String.t() => non_neg_integer()}
  def count(_active, %{filter_values: values, current_user: user, master_user?: master?}) do
    filters = Info.filters(Workflow)

    Workflow
    |> Ash.Query.new()
    |> QueryBuilder.Default.apply_filters_to_query(values, filters, nil)
    |> Ash.Query.for_read(archived(master?), %{}, actor: user, tenant: user.site_id)
    |> Ash.count()
    |> case do
      {:ok, archived} -> %{"archived" => archived}
      {:error, _error} -> %{}
    end
  end

  defp archived(true), do: :master_archived
  defp archived(false), do: :archived
end
