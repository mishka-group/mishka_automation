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

  `tell/3` sends the bell's message to each of its people (`MishkaCmsCore.Notify`) with a link to
  the Control room's log kept to the alert's rule (`log_params/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Run.Log

  @quiet_from 22
  @quiet_to 7

  @doc "How many lines of the alert's site match its rule within its window up to `now`."
  @spec count(map(), DateTime.t()) :: non_neg_integer()
  def count(alert, now \\ DateTime.utc_now()) do
    alert
    |> matching(now)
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

    if alert.quiet and quiet_hour?(now, zone),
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

  @doc "Whether `now` is between 22:00 and 07:00 in `zone`."
  @spec quiet_hour?(DateTime.t(), String.t()) :: boolean()
  def quiet_hour?(now, zone) do
    hour =
      case DateTime.shift_zone(now, zone) do
        {:ok, local} -> local.hour
        {:error, _zone} -> now.hour
      end

    hour >= @quiet_from or hour < @quiet_to
  end

  defp within?(nil, _alert, _now), do: false
  defp within?(at, alert, now), do: DateTime.diff(now, at, :second) < alert.within * 60

  @doc """
  Tells the alert's people in their bell: `count` matching lines now, or, for `:morning`, the
  windows it kept in quiet hours.
  """
  @spec tell(map(), :tell | :morning, non_neg_integer()) :: :ok
  def tell(alert, kind, count) do
    MishkaCmsCore.Notify.deliver(
      %{
        type: "automation:control:alert",
        title: gettext("Alert: %{name}", name: alert.name),
        body: body(alert, kind, count),
        icon: "bell",
        link: MishkaAutomationWeb.Routes.control_path(log_params(alert)),
        source: "mishka_automation"
      },
      users: alert.people,
      site_id: alert.site_id
    )

    :ok
  end

  defp body(alert, :tell, count) do
    held =
      if alert.held > 0,
        do:
          " " <>
            ngettext(
              "It also went over once in the quiet hours.",
              "It also went over %{count} times in the quiet hours.",
              alert.held
            ),
        else: ""

    ngettext(
      "%{count} event in the last %{minutes} min, more than its line of %{line}.",
      "%{count} events in the last %{minutes} min, more than its line of %{line}.",
      count,
      minutes: alert.within,
      line: alert.more_than
    ) <> held
  end

  defp body(alert, :morning, _count) do
    ngettext(
      "It went over its line once in the quiet hours: more than %{line} events within %{minutes} min.",
      "It went over its line %{count} times in the quiet hours: more than %{line} events within %{minutes} min.",
      alert.held,
      line: alert.more_than,
      minutes: alert.within
    )
  end

  @doc "The Control room's address params that keep the log to the alert's rule."
  @spec log_params(map()) :: map()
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
      "system" => gettext("System")
    }

    Map.get(labels, to_string(source || ""), gettext("Any source"))
  end

  @doc "A level's name in words."
  @spec level_label(String.t() | nil) :: String.t()
  def level_label("warn"), do: gettext("Warnings and errors")
  def level_label(_error), do: gettext("Errors only")
end
