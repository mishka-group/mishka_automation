# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.RunsByDay do
  @moduledoc """
  A workflow's `runs_by_day`: its runs outside the sandbox on each of the last 14 days of its site
  (`MishkaAutomation.SiteClock`), the oldest first, with the failed ones apart, in one grouped read:
  `[%{"day" => "2026-12-27", "runs" => 4, "failed" => 1}]`.

  The site is the read's tenant; a read with no tenant counts the days of the Global clock. Each day is
  handed to the database as the two moments it lies between, so a day the clock changes on has its 23 or
  25 hours.
  """

  use Ash.Resource.Calculation

  import Ash.Expr

  alias MishkaAutomation.SiteClock

  @days 14

  @impl true
  def expression(_opts, context) do
    site_id = Map.get(context, :tenant)
    today = SiteClock.today(site_id)
    zone = SiteClock.zone(site_id)
    days = Enum.map((1 - @days)..0//1, &Date.add(today, &1))
    [first | _later] = edges = Enum.map(days ++ [Date.add(today, 1)], &edge(&1, zone))

    expr(
      fragment(
        """
        (SELECT jsonb_agg(jsonb_build_object('day', c.day, 'runs', c.runs, 'failed', c.failed) ORDER BY c.day)
         FROM (SELECT d.day, count(r.id) AS runs, count(r.id) FILTER (WHERE r.state = 'failed') AS failed
               FROM unnest(string_to_array(?, ',')::date[], string_to_array(?, ',')::timestamp[],
                           string_to_array(?, ',')::timestamp[]) AS d(day, starts, ends)
               LEFT JOIN mishka_automation_runs AS r
                 ON r.workflow_id = ? AND NOT r.sandbox AND r.inserted_at >= ?::text::timestamp
                   AND r.inserted_at >= d.starts AND r.inserted_at < d.ends
               GROUP BY d.day) AS c)
        """,
        ^Enum.join(days, ","),
        ^(edges |> Enum.drop(-1) |> Enum.join(",")),
        ^(edges |> Enum.drop(1) |> Enum.join(",")),
        id,
        ^first
      )
    )
  end

  defp edge(day, zone),
    do: day |> SiteClock.starts_at(zone) |> DateTime.to_naive() |> NaiveDateTime.to_iso8601()
end
