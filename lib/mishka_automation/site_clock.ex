# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SiteClock do
  @moduledoc """
  The clock of a site: when its day begins, which day "today" is, and what a time on a page reads.
  A moment is kept in UTC; this says which clock it is told on.

      SiteClock.zone(site.id)                      #=> "Europe/Berlin"
      SiteClock.today(site.id)                     #=> ~D[2026-12-27]
      SiteClock.day_start(site.id)                 #=> ~U[2026-12-26 23:00:00Z]
      SiteClock.text(run.inserted_at, "%H:%M", site.id) #=> "20:04"

  ## Where the zone comes from

  The CMS keeps one time zone for each site, "Time zone of this site" in its General settings
  (`site.time_zone`, `MishkaCmsCore.Runtime.TimeZones`). A site that set none follows the Global one,
  and that is `Etc/UTC` until a master changes it.

  A core from before that setting has no zone of a site. There the day is read in the zone of
  "Defaults for triggers" (`MishkaAutomation.Triggers.Defaults`), and `Etc/UTC` without one.
  `of_core?/0` is the one place that tells the two apart.

  ## A schedule

  A schedule keeps `same/0` (`"site"`) to follow its site, or the name of a zone of its own.
  `settled/2` puts the zone in its place whenever the next time is worked out, and
  `MishkaAutomation.Hooks.SiteZone` works it out again when a site changes its zone.

  ## A page

  `text/2` and `local/1` tell a moment on the clock of the page: the site its admin works in, the Global
  one for a master on All sites. Give the site's id where the moment belongs to one site, and always in
  a job, which has no page.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Settings

  @core MishkaCmsCore.Runtime.TimeZones
  @compile {:no_warn_undefined, @core}
  @setting "site.time_zone"
  @older "automation.triggers.timezone"
  @utc "Etc/UTC"
  @same "site"

  @typedoc """
  The site whose clock it is: its id, a person or a record of it (its `site_id`), `nil` for every site
  (the Global clock).
  """
  @type site_id ::
          String.t()
          | %{:site_id => String.t() | nil, optional(atom()) => term()}
          | nil

  @doc "What a schedule and the site's default keep to follow the site's own time zone."
  @spec same() :: String.t()
  def same, do: @same

  @doc "Whether the core keeps a time zone for each site, see the moduledoc."
  @spec of_core?() :: boolean()
  def of_core?, do: not is_nil(Settings.definition(@setting))

  @doc "The key of the setting `zone/1` reads."
  @spec setting() :: String.t()
  def setting, do: if(of_core?(), do: @setting, else: @older)

  @doc "The time zone of `site_id`. From the settings' cache, with no query."
  @spec zone(site_id()) :: String.t()
  def zone(%{site_id: site_id}), do: zone(site_id)

  def zone(site_id) do
    case Settings.get(setting(), @utc, site_id) do
      zone when is_binary(zone) and zone not in ["", @same] -> zone
      _none -> @utc
    end
  end

  @doc """
  What a person calls `zone`, where its name is what they read ("Times in Central European Time, Berlin"):
  its name in their language where the core has one, else as it is written, `Etc/UTC` as "UTC". A time on
  a page stands without it, since every page is on its site's clock.
  """
  @spec zone_name(String.t()) :: String.t()
  def zone_name(zone) do
    case of_core?() do
      true -> core().name(zone)
      false -> String.replace_prefix(zone, "Etc/", "")
    end
  end

  @doc "How many seconds the clock of `site_id` is ahead of UTC now, below zero when it is behind."
  @spec ahead(site_id()) :: integer()
  def ahead(site_id) do
    %{utc_offset: utc, std_offset: summer} = local(DateTime.utc_now(), site_id)
    utc + summer
  end

  @doc "`at` on the clock of `site_id`."
  @spec local(DateTime.t(), site_id()) :: DateTime.t()
  def local(%DateTime{} = at, site_id), do: shift(at, zone(site_id))

  @doc "`at` on the clock of the page, see the moduledoc; a time already on another clock than UTC keeps it."
  @spec local(DateTime.t()) :: DateTime.t()
  def local(%DateTime{time_zone: @utc} = at), do: shift(at, page_zone())
  def local(%DateTime{} = at), do: at

  @doc "The time zone of the page, see the moduledoc."
  @spec page_zone() :: String.t()
  def page_zone do
    case of_core?() do
      true -> core().current()
      false -> @utc
    end
  end

  defp core, do: @core

  @doc """
  `at` on the clock of `zone`; as it is for a zone this server does not know.

      iex> MishkaAutomation.SiteClock.shift(~U[2026-07-03 18:04:00Z], "Europe/Berlin").hour
      20
      iex> MishkaAutomation.SiteClock.shift(~U[2026-07-03 18:04:00Z], "Nowhere/Known").hour
      18
  """
  @spec shift(DateTime.t(), String.t()) :: DateTime.t()
  def shift(%DateTime{time_zone: zone} = at, zone), do: at

  def shift(%DateTime{} = at, zone) do
    case DateTime.shift_zone(at, zone) do
      {:ok, local} -> local
      {:error, _unknown} -> at
    end
  end

  @doc "The day it is on `site_id` at `now`."
  @spec today(site_id(), DateTime.t()) :: Date.t()
  def today(site_id, now \\ DateTime.utc_now()), do: now |> local(site_id) |> DateTime.to_date()

  @doc "The day it is on the clock of the page at `now`."
  @spec page_today(DateTime.t()) :: Date.t()
  def page_today(now \\ DateTime.utc_now()), do: now |> local() |> DateTime.to_date()

  @doc """
  The moment, in UTC, the day of `now` begins on `site_id`: what a read of "today" compares with. With
  `days`, that many days later, or earlier for a number below zero.
  """
  @spec day_start(site_id(), DateTime.t(), integer()) :: DateTime.t()
  def day_start(site_id, now \\ DateTime.utc_now(), days \\ 0),
    do: starts_at(now |> local(site_id) |> DateTime.to_date() |> Date.add(days), zone(site_id))

  @doc "The moment, in UTC, the month of `now` begins on `site_id`."
  @spec month_start(site_id(), DateTime.t()) :: DateTime.t()
  def month_start(site_id, now \\ DateTime.utc_now()),
    do: site_id |> today(now) |> Date.beginning_of_month() |> starts_at(zone(site_id))

  @doc """
  The moment, in UTC, the day `date` begins in `zone`. Where a change to summer time leaves midnight
  out it is the first moment after, and where midnight comes twice the first of the two.

      iex> MishkaAutomation.SiteClock.starts_at(~D[2026-12-27], "Europe/Berlin")
      ~U[2026-12-26 23:00:00.000000Z]
      iex> MishkaAutomation.SiteClock.starts_at(~D[2026-03-29], "Asia/Beirut")
      ~U[2026-03-28 22:00:00.000000Z]
  """
  @spec starts_at(Date.t(), String.t()) :: DateTime.t()
  def starts_at(%Date{} = date, zone) do
    case DateTime.new(date, ~T[00:00:00.000000], zone) do
      {:ok, at} -> DateTime.shift_zone!(at, @utc)
      {:ambiguous, first, _second} -> DateTime.shift_zone!(first, @utc)
      {:gap, _before, just_after} -> just_after |> DateTime.shift_zone!(@utc) |> whole()
      {:error, _unknown} -> DateTime.new!(date, ~T[00:00:00.000000])
    end
  end

  defp whole(at), do: %{at | microsecond: {0, 6}}

  @doc """
  `at` written by `Calendar.strftime/2`'s `format` on the clock of `site_id`, on the page's own without
  one. A `NaiveDateTime` is read as UTC, as the database keeps it; a `Date` and a `Time` are on no
  clock and are written as they are; nothing reads as an empty text.

      iex> MishkaAutomation.SiteClock.text(~D[2026-07-03], "%-d %b")
      "3 Jul"
      iex> MishkaAutomation.SiteClock.text(nil, "%H:%M")
      ""
  """
  @spec text(term(), String.t(), site_id() | :page) :: String.t()
  def text(at, format, site_id \\ :page)
  def text(nil, _format, _site_id), do: ""
  def text(%DateTime{} = at, format, :page), do: at |> local() |> Calendar.strftime(format)

  def text(%DateTime{} = at, format, site_id),
    do: at |> local(site_id) |> Calendar.strftime(format)

  def text(%NaiveDateTime{} = at, format, site_id),
    do: at |> DateTime.from_naive!(@utc) |> text(format, site_id)

  def text(%struct{} = day_or_time, format, _site_id) when struct in [Date, Time],
    do: Calendar.strftime(day_or_time, format)

  @doc ~s|The whole of a moment on the clock of `site_id`, on the page's own without one: "3 Nov 2026, 14:05".|
  @spec full(DateTime.t(), site_id() | :page) :: String.t()
  def full(%DateTime{} = at, site_id \\ :page), do: text(at, "%-d %b %Y, %H:%M", site_id)

  ## A schedule

  @doc """
  The time zone a schedule's `settings` name on `site_id`: its own, else the site's.
  """
  @spec schedule_zone(map(), site_id()) :: String.t()
  def schedule_zone(settings, site_id) do
    case settings["timezone"] do
      zone when is_binary(zone) and zone not in ["", @same] -> zone
      _same -> zone(site_id)
    end
  end

  @doc "Whether a schedule's `settings` follow the site's time zone."
  @spec follows?(map()) :: boolean()
  def follows?(settings), do: settings["timezone"] in [nil, "", @same]

  @doc "A trigger's `settings` with the time zone they name on `site_id` in its place."
  @spec settled(map(), site_id()) :: map()
  def settled(settings, site_id),
    do: Map.put(settings, "timezone", schedule_zone(settings, site_id))

  @doc "Whether `value` names the site's zone or one this server knows."
  @spec known?(term()) :: boolean()
  def known?(@same), do: true
  def known?(zone) when is_binary(zone), do: match?({:ok, _now}, DateTime.now(zone))
  def known?(_value), do: false

  @doc """
  The time zones a form offers, as `{label, zone}`: "Same as the site" with the zone of `site_id`, then
  every zone (`zones/0`).
  """
  @spec options(site_id()) :: [{String.t(), String.t()}]
  def options(site_id), do: [{same_text(site_id), @same} | zones()]

  @doc ~s|"Same as the site (Central European Time, Berlin)".|
  @spec same_text(site_id()) :: String.t()
  def same_text(site_id),
    do: gettext("Same as the site ({$zone})", zone: site_id |> zone() |> zone_name())

  @doc """
  Every time zone this server knows as `{label, zone}`: by its name, city and difference to UTC in the
  reader's language where the core has them, else by its IANA name, UTC first.
  """
  @spec zones() :: [{String.t(), String.t()}]
  def zones do
    case of_core?() do
      true ->
        core().choices()

      false ->
        Localize.DateTime.Timezone.known_timezones()
        |> Enum.filter(&match?({:ok, _now}, DateTime.now(&1)))
        |> Enum.reject(&(&1 == @utc))
        |> Enum.sort()
        |> Enum.dedup()
        |> then(&[@utc | &1])
        |> Enum.map(&{&1, &1})
    end
  end
end
