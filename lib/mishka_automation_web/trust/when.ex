# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.When do
  @moduledoc """
  Times on the Trust page (#168) in the site's time zone (`MishkaAutomation.SiteClock`), never
  bare UTC: "today 14:05", "Nov 3, 14:05", "Nov 3, 2025" when the year
  is not this one, and the zone's name for a title, so a reader knows which clock it is.

  "This month" in the counts of How levels work and Never allowed starts at
  `MishkaAutomation.Workflow.Trust.month_start/2`, the site's month in the same zone.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.SiteClock
  alias MishkaCmsCore.Localized

  @doc "When `at` was, in the time zone of `site_id` (see the moduledoc)."
  @spec text(DateTime.t() | nil, String.t() | nil, DateTime.t()) :: String.t()
  def text(at, site_id, now \\ DateTime.utc_now())
  def text(nil, _site_id, _now), do: ""

  def text(%DateTime{} = at, site_id, now) do
    local = SiteClock.local(at, site_id)
    today = SiteClock.local(now, site_id)

    cond do
      DateTime.to_date(local) == DateTime.to_date(today) ->
        gettext("today {$time}", time: Calendar.strftime(local, "%H:%M"))

      local.year == today.year ->
        Localized.datetime(local, :MMMdHm, time_zone: local.time_zone)

      true ->
        Localized.date(local, :yMMMd, time_zone: local.time_zone)
    end
  end

  @doc """
  How long something that ends at `at` holds, in the time zone of `site_id`: "until the end of Jan 4,
  2027" when it ends with that day, else "until Jan 4, 2027".
  """
  @spec until(DateTime.t(), String.t() | nil) :: String.t()
  def until(%DateTime{} = at, site_id) do
    day = Localized.date(at, :yMMMd, time_zone: SiteClock.zone(site_id))

    case SiteClock.today(site_id, at) == SiteClock.today(site_id, DateTime.add(at, 1, :second)) do
      true -> gettext("until {$day}", day: day)
      false -> gettext("until the end of {$day}", day: day)
    end
  end

  @doc ~s|The full time of `at` with its zone, for a title: "Nov 3, 2026, 14:05".|
  @spec title(DateTime.t() | nil, String.t() | nil) :: String.t() | nil
  def title(nil, _site_id), do: nil

  def title(%DateTime{} = at, site_id) do
    SiteClock.full(at, site_id)
  end
end
