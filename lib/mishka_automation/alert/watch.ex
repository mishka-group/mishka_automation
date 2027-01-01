# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Alert.Watch do
  @moduledoc """
  What one check of a `MishkaAutomation.Alert` does: `count/2` counts its matching lines of the log
  (`MishkaAutomation.RunEvent`, through `MishkaAutomation.Run.Log`'s own filters), one query, and
  `decide/4` says what follows from the count, the alert and the time in its site's zone:

    * `:tell` - over its line, outside quiet hours, and nobody told within its window: tell its
      people now, with the windows kept overnight if any;
    * `:hold` - over its line in quiet hours, and no window kept within its window: keep one more;
    * `:morning` - quiet hours are over and windows were kept: tell them in one message;
    * `:none` - nothing to do.

  ## Quiet hours

  With `quiet` off an alert tells at any hour. With it on, it is quiet in its own window
  (`window/1`), read in the site's time zone: from `quiet_from` to `quiet_to` (22:00 to 07:00
  when not set), on the days of `quiet_days` (every day when not set), until `quiet_until` (no
  end when nil). A window whose end is earlier than its start crosses midnight and belongs to the
  day it starts on, so Friday's 22:00 to 07:00 runs into Saturday morning and only Friday has to be
  picked. A start equal to its end is quiet the whole day. After the `quiet_until` day no window
  starts. What goes over its line in a window is kept (`:hold`), and the first check after it
  sends one message for every window kept (`:morning`).

  `tell/3` sends its message, with a link to the Control room's log kept to the alert's rule
  (`log_params/1`), to each of its targets (`MishkaAutomation.Alert.Deliver`): its people's bell,
  a decision card for them, or a target a plugin adds.

  An alert whose source is "Receipts" counts saved agent receipts in place of lines and says what
  they say: `MishkaAutomation.Alert.OnReceipts`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Alert.OnReceipts
  alias MishkaAutomation.Run.Log
  alias MishkaCmsCore.Localized

  @quiet_from ~T[22:00:00]
  @quiet_to ~T[07:00:00]
  @days ~w(mon tue wed thu fri sat sun)

  @doc "How many lines (or receipts) of the alert's site match its rule within its window up to `now`."
  @spec count(map(), DateTime.t()) :: non_neg_integer()
  def count(alert, now \\ DateTime.utc_now()) do
    case OnReceipts.on?(alert) do
      true -> OnReceipts.matching(alert, now)
      false -> matching(alert, now)
    end
    |> Ash.Query.set_tenant(alert.site_id)
    |> Ash.count(authorize?: false)
    |> case do
      {:ok, count} -> count
      {:error, _error} -> 0
    end
  end

  @doc """
  The lines of the log the alert counts at `now`: of its site, within its window, of its level
  and up, of its source and holding its words. A query of `MishkaAutomation.RunEvent`, no tenant
  set, so the Control room counts every alert it shows in one aggregate.
  """
  @spec matching(map(), DateTime.t()) :: Ash.Query.t()
  def matching(alert, now \\ DateTime.utc_now()) do
    since = DateTime.add(now, -alert.within * 60, :second)

    MishkaAutomation.RunEvent
    |> Ash.Query.new()
    |> Log.filter(%{since: since, level: alert.level, source: alert.source})
    |> Ash.Query.filter(site_id == ^alert.site_id)
    |> contains(alert.contains)
  end

  defp contains(query, words) when is_binary(words) and words != "" do
    words = String.downcase(words)
    Ash.Query.filter(query, contains(string_downcase(message), ^words))
  end

  defp contains(query, _words), do: query

  @doc """
  What a check does with `count` matching lines (see the moduledoc), at `now` (UTC) in the site's
  time zone `zone`.
  """
  @spec decide(map(), non_neg_integer(), DateTime.t(), String.t()) ::
          :tell | :hold | :morning | :none
  def decide(alert, count, now, zone) do
    over? = count > alert.more_than

    if alert.quiet and quiet_hour?(alert, now, zone),
      do: in_quiet(alert, over?, now),
      else: awake(alert, over?, now)
  end

  defp in_quiet(alert, over?, now) do
    if over? and not within?(alert.held_at, alert, now), do: :hold, else: :none
  end

  defp awake(alert, over?, now) do
    cond do
      over? and not within?(alert.told_at, alert, now) -> :tell
      alert.held > 0 -> :morning
      true -> :none
    end
  end

  @doc "The days a quiet window may repeat on, Monday first, as `quiet_days` holds them."
  @spec days() :: [String.t()]
  def days, do: @days

  @doc """
  The alert's quiet window: `%{from:, to:, days:, until:}`, its own values or the defaults
  (22:00 to 07:00, every day, no end) for those it does not hold.
  """
  @spec window(map()) :: %{
          from: Time.t(),
          to: Time.t(),
          days: [String.t()],
          until: Date.t() | nil
        }
  def window(alert) do
    %{
      from: Map.get(alert, :quiet_from) || @quiet_from,
      to: Map.get(alert, :quiet_to) || @quiet_to,
      days: Map.get(alert, :quiet_days) || @days,
      until: Map.get(alert, :quiet_until)
    }
  end

  @doc """
  Whether `now` is in one of the alert's quiet windows, in `zone` (UTC when the zone is unknown),
  as the moduledoc says: within its hours, on a picked day the window started on, and not after
  its `quiet_until` day.
  """
  @spec quiet_hour?(map(), DateTime.t(), String.t()) :: boolean()
  def quiet_hour?(alert, now, zone) do
    window = window(alert)

    local =
      case DateTime.shift_zone(now, zone) do
        {:ok, local} -> local
        {:error, _zone} -> now
      end

    case started(window, DateTime.to_date(local), DateTime.to_time(local)) do
      nil -> false
      day -> day_key(day) in window.days and not ended?(day, window.until)
    end
  end

  defp started(%{from: from, to: to}, date, time) do
    from_passed? = Time.compare(time, from) != :lt
    before_end? = Time.compare(time, to) == :lt

    case Time.compare(from, to) do
      :eq -> date
      :lt when from_passed? and before_end? -> date
      :lt -> nil
      :gt when from_passed? -> date
      :gt when before_end? -> Date.add(date, -1)
      :gt -> nil
    end
  end

  defp day_key(date), do: Enum.at(@days, Date.day_of_week(date) - 1)

  defp ended?(_day, nil), do: false
  defp ended?(day, until), do: Date.after?(day, until)

  @doc """
  The alert's quiet window in words, as its form's toggle and its drawer say it: "Quiet between
  22:00 and 07:00", with its days when they are not every day ("on weekdays", "on Mon, Wed") and
  its last day when it has one ("until Dec 31, 2026"); "Quiet all day" when it starts as it ends.
  An alert with `quiet: false` has no window to read: it says it tells at any hour.
  """
  @spec quiet_words(map()) :: String.t()
  def quiet_words(%{quiet: false}), do: gettext("No quiet hours: it tells at any hour")

  def quiet_words(alert) do
    window = window(alert)

    hours =
      case Time.compare(window.from, window.to) do
        :eq ->
          gettext("Quiet all day")

        _apart ->
          plain("default", gettext_noop("Quiet between {$from} and {$to}"),
            from: clock(window.from),
            to: clock(window.to)
          )
      end

    [hours, days_words(window.days), until_words(window.until)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(", ")
  end

  defp clock(time), do: Calendar.strftime(time, "%H:%M")

  defp days_words(days) do
    picked = Enum.filter(@days, &(&1 in days))

    cond do
      picked == @days ->
        nil

      picked == ~w(mon tue wed thu fri) ->
        gettext("on weekdays")

      picked == ~w(sat sun) ->
        gettext("on weekends")

      true ->
        plain("default", gettext_noop("on {$days}"),
          days: Enum.map_join(picked, ", ", &day_label/1)
        )
    end
  end

  defp until_words(nil), do: nil

  defp until_words(until),
    do: plain("default", gettext_noop("until {$day}"), day: Localized.date(until, :yMMMd))

  @doc "A day of `days/0` in words, as the form's day picks and `quiet_words/1` say it."
  @spec day_label(String.t()) :: String.t()
  def day_label("mon"), do: gettext("Mon")
  def day_label("tue"), do: gettext("Tue")
  def day_label("wed"), do: gettext("Wed")
  def day_label("thu"), do: gettext("Thu")
  def day_label("fri"), do: gettext("Fri")
  def day_label("sat"), do: gettext("Sat")
  def day_label("sun"), do: gettext("Sun")

  defp within?(nil, _alert, _now), do: false
  defp within?(at, alert, now), do: DateTime.diff(now, at, :second) < alert.within * 60

  @doc """
  Tells the alert's targets: `count` matching lines now, or, for `:morning`, the windows it kept
  in quiet hours.
  """
  @spec tell(map(), :tell | :morning, non_neg_integer()) :: :ok
  def tell(%{source: "receipt"} = alert, kind, count), do: OnReceipts.tell(alert, kind, count)

  def tell(alert, kind, count) do
    MishkaAutomation.Alert.Deliver.deliver(alert, %{
      title: plain("default", gettext_noop("Alert: {$name}"), name: alert.name),
      body: body(alert, kind, count),
      link: MishkaAutomationWeb.Routes.control_path(log_params(alert))
    })
  end

  defp body(alert, :tell, count) do
    held =
      if alert.held > 0,
        do:
          " " <>
            plain(
              "default",
              gettext_noop(
                ".input {$count :number}\n.match $count\none {{It also went over once in the quiet hours.}}\n* {{It also went over {$count} times in the quiet hours.}}"
              ),
              count: alert.held
            ),
        else: ""

    plain(
      "default",
      gettext_noop(
        ".input {$count :number}\n.match $count\none {{{$count} event in the last {$minutes} min, more than its line of {$line}.}}\n* {{{$count} events in the last {$minutes} min, more than its line of {$line}.}}"
      ),
      minutes: alert.within,
      line: alert.more_than,
      count: count
    ) <> held
  end

  defp body(alert, :morning, _count) do
    plain(
      "default",
      gettext_noop(
        ".input {$count :number}\n.match $count\none {{It went over its line once in the quiet hours: more than {$line} events within {$minutes} min.}}\n* {{It went over its line {$count} times in the quiet hours: more than {$line} events within {$minutes} min.}}"
      ),
      line: alert.more_than,
      minutes: alert.within,
      count: alert.held
    )
  end

  @doc "The Control room's address params that keep the log to the alert's rule."
  @spec log_params(map()) :: map()
  def log_params(%{source: "receipt"} = alert), do: OnReceipts.log_params(alert)

  def log_params(alert) do
    window = if alert.within > 60, do: "day", else: "hour"

    %{"level" => alert.level, "source" => alert.source, "q" => alert.contains, "window" => window}
    |> Map.reject(fn {_key, value} -> value in [nil, ""] end)
  end

  @doc "A source's name in words, as the form's select and the drawer say it."
  @spec source_label(String.t() | atom() | nil) :: String.t()
  def source_label(source) do
    labels = %{
      "run" => gettext("Runs"),
      "step" => gettext("Steps"),
      "model" => gettext("Models"),
      "tool" => gettext("Tools"),
      "check" => gettext("Checks"),
      "decision" => gettext("Decisions"),
      "channel" => gettext("Channels"),
      "agent" => gettext("Coding agents"),
      "receipt" => gettext("Receipts"),
      "system" => gettext("System")
    }

    Map.get(labels, to_string(source || ""), gettext("Any source"))
  end

  @doc "A level's name in words."
  @spec level_label(String.t() | nil) :: String.t()
  def level_label("warn"), do: gettext("Warnings and errors")
  def level_label(_error), do: gettext("Errors only")
end
