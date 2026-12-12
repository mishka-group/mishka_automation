# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.When do
  @moduledoc """
  Times on the Trust page (#168) in the site's time zone (`MishkaAutomation.Run.List.zone/1`, the
  site's `timezone` setting), never bare UTC: "today 14:05", "3 Nov", "3 Nov 2025" when the year
  is not this one, and the zone's name for a title, so a reader knows which clock it is.

  `month_start/2` is the first moment of the site's month, the start of "this month" in the
  counts of How levels work and Never allowed.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Run.List, as: RunList

  @doc "When `at` was, in the time zone of `site_id` (see the moduledoc)."
  @spec text(DateTime.t() | nil, String.t() | nil, DateTime.t()) :: String.t()
  def text(at, site_id, now \\ DateTime.utc_now())
  def text(nil, _site_id, _now), do: ""

  def text(%DateTime{} = at, site_id, now) do
    zone = RunList.zone(site_id)
    local = shift(at, zone)
    today = shift(now, zone)

    cond do
      DateTime.to_date(local) == DateTime.to_date(today) ->
        gettext("today %{time}", time: Calendar.strftime(local, "%H:%M"))

      local.year == today.year ->
        Calendar.strftime(local, "%-d %b %H:%M")

      true ->
        Calendar.strftime(local, "%-d %b %Y")
    end
  end

  @doc ~s|The full time of `at` with its zone, for a title: "3 Nov 2026, 14:05 (Europe/Berlin)".|
  @spec title(DateTime.t() | nil, String.t() | nil) :: String.t() | nil
  def title(nil, _site_id), do: nil

  def title(%DateTime{} = at, site_id) do
    zone = RunList.zone(site_id)
    local = shift(at, zone)
    Calendar.strftime(local, "%-d %b %Y, %H:%M") <> " (" <> zone <> ")"
  end

  @doc """
  The first moment of this month on the site `site_id`'s clock, in UTC; a master on All sites
  (`nil`) counts by the default zone.
  """
  # TODO: use the engine's site-month helper once it lands (#168)
  @spec month_start(String.t() | nil, DateTime.t()) :: DateTime.t()
  def month_start(site_id, now \\ DateTime.utc_now()) do
    zone = RunList.zone(site_id)
    first = now |> shift(zone) |> DateTime.to_date() |> Date.beginning_of_month()

    with {:ok, local} <- DateTime.new(first, ~T[00:00:00], zone),
         {:ok, start} <- DateTime.shift_zone(local, "Etc/UTC") do
      %{start | microsecond: {0, 6}}
    else
      _unknown_zone -> DateTime.new!(first, ~T[00:00:00.000000])
    end
  end

  defp shift(at, zone) do
    case DateTime.shift_zone(at, zone) do
      {:ok, local} -> local
      {:error, _unknown_zone} -> at
    end
  end
end
