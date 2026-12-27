# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.Today do
  @moduledoc """
  How many of a record's rows are of today, on the site's clock (`MishkaAutomation.SiteClock`): the runs
  of a workflow, the calls of an MCP client, or a number of the starts nobody sees a row of
  (`MishkaAutomation.StartCount`).

      calculate :runs_today, :integer, {MishkaAutomation.Resources.Calculations.Today, of: :runs}

  The site is the read's tenant, as for `MishkaAutomation.Resources.Calculations.Evidence`; a read with
  no tenant, a master's across sites, counts the day of the Global clock. It is one more count of the
  record's own read, never a query of its own.
  """

  use Ash.Resource.Calculation

  import Ash.Expr

  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.StartCount

  @starts StartCount.counted()

  @impl true
  def init(opts) do
    case opts[:of] in ([:runs, :calls] ++ @starts) do
      true -> {:ok, opts}
      false -> {:error, "`of` is :runs, :calls or one of #{inspect(@starts)}"}
    end
  end

  @impl true
  def expression(opts, context),
    do: of(opts[:of], context |> Map.get(:tenant) |> SiteClock.day_start())

  defp of(:runs, since) do
    expr(
      count(live_runs,
        query: [filter: expr(inserted_at >= ^since)],
        multitenancy: :bypass,
        authorize?: false
      )
    )
  end

  defp of(:calls, since) do
    expr(
      count(calls,
        query: [filter: expr(inserted_at >= ^since)],
        read_action: :engine_read,
        authorize?: false
      )
    )
  end

  defp of(field, since) when field in @starts do
    expr(
      sum(start_counts,
        field: ^field,
        query: [filter: expr(minute >= ^since)],
        multitenancy: :bypass,
        authorize?: false
      )
    )
  end
end
