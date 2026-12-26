# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Clock do
  @moduledoc """
  When a schedule fires next: its cron line (`crontab`) read in its time zone, answered in UTC,
  always strictly after the time given, at the start of a minute.

  Every IANA zone is known: the core makes `tz` Elixir's time zone database at boot
  (`MishkaCmsCore.Application.put_time_zone_database/0`), and
  `MishkaAutomationWeb.Templates.WorkflowParts.timezone_options/0` offers the zones it knows. A
  zone it does not know is read as UTC.
  """

  alias Crontab.CronExpression.Parser
  alias Crontab.Scheduler

  @doc "The next time `cron` fires in `timezone` after `from`, in UTC; nil for a line it cannot read."
  @spec next(String.t(), String.t() | nil, DateTime.t()) :: DateTime.t() | nil
  def next(cron, timezone, from \\ DateTime.utc_now()) when is_binary(cron) do
    start =
      from
      |> DateTime.add(1, :minute)
      |> Map.merge(%{second: 0, microsecond: {0, 0}})
      |> local(timezone || "Etc/UTC")

    with {:ok, expression} <- Parser.parse(String.trim(cron)),
         {:ok, at} <- Scheduler.get_next_run_date(expression, start) do
      utc(at)
    else
      _unreadable -> nil
    end
  end

  @doc "`at` on the clock of `zone`; as it is for a zone this server does not know."
  @spec local(DateTime.t(), String.t()) :: DateTime.t()
  def local(%DateTime{} = at, "Etc/UTC"), do: at
  def local(%DateTime{} = at, "UTC"), do: at

  def local(%DateTime{} = at, zone) do
    case DateTime.shift_zone(at, zone) do
      {:ok, shifted} -> shifted
      {:error, _unknown} -> at
    end
  end

  defp utc(%DateTime{} = at) do
    {:ok, in_utc} = DateTime.shift_zone(at, "Etc/UTC")
    in_utc
  end

  defp utc(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")
end
