# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.Words do
  @moduledoc """
  What every page says about a run, in one place, so Runs, One run and One workflow say the same
  words (#29, #57): its number (`#48,214`), its state word (from its `shown_state`, as
  `MishkaAutomationWeb.Design.run_state/1` names it and `Components.run_pill/1` draws it), who
  started it (its `started_by_text`), the line under its progress, and how long it took.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.Design
  alias MishkaCmsCore.Localized

  @doc ~s(The run's number as the pages print it: "#48,214".)
  @spec number(map()) :: String.t()
  def number(%{number: number}) when is_integer(number), do: "#" <> thousands(number)

  defp thousands(number) do
    number
    |> Integer.to_string()
    |> String.reverse()
    |> String.graphemes()
    |> Enum.chunk_every(3)
    |> Enum.map_join(",", &Enum.join/1)
    |> String.reverse()
  end

  @doc "The state word of a shown state (`:held`, `:needs`, `:run`, `:wait`, `:fail`, `:ok`, `:asked`, `:warned`, `:stopped`, `:skipped`, `:sandbox`)."
  @spec state(atom()) :: String.t()
  def state(shown_state), do: Design.run_state(shown_state).label

  @doc "Who or what started the run, from its loaded `started_by_text`."
  @spec started_by(map()) :: String.t()
  def started_by(%{started_by_text: text}) when is_binary(text), do: text
  def started_by(_run), do: gettext("someone")

  @doc """
  The line under a run's progress (#29): "ran to the end", `ended at "Agent"` (it has an
  `ended_on`), `at "Fetch"`, `waits at "Ask"`,
  `held by a budget at "Draft"`, `stopped at "Fetch"`, `failed at "Fetch"`, "waits its turn", or, held by the site's runs at
  once, "waits its turn: the site runs its most at once", or by the workflow's starts a minute, and
  what is missing for one that waits for a tool that is off (`needs_text`).
  Takes `shown_state`, `held_for` and
  `current_step_name`.
  """
  @spec progress(map()) :: String.t()
  def progress(%{shown_state: state, ended_on: outcome, current_step_name: step})
      when state in [:ok, :asked, :warned, :sandbox] and is_binary(outcome) and is_binary(step),
      do: gettext("ended at \"{$step}\"", step: step)

  def progress(%{shown_state: state}) when state in [:ok, :asked, :warned, :sandbox],
    do: gettext("ran to the end")

  def progress(%{shown_state: :skipped}),
    do: gettext("skipped: a connection it uses is refused")

  def progress(%{shown_state: :held, held_for: :site}),
    do: gettext("waits its turn: the site runs its most at once")

  def progress(%{shown_state: :held, held_for: :per_minute}),
    do: gettext("waits its turn: its workflow starts only so many a minute")

  def progress(%{shown_state: :held, held_for: :guard}),
    do: gettext("waits at a limit on words from outside")

  def progress(%{shown_state: :needs, state: :held, needs_text: what}) when is_binary(what),
    do: gettext("waits to start: {$what}", what: what)

  def progress(%{shown_state: :needs, state: :held}),
    do: gettext("waits to start: something it needs is off")

  def progress(%{shown_state: :needs, needs_text: what, current_step_name: step})
      when is_binary(what) and is_binary(step),
      do: gettext("waits at \"{$step}\": {$what}", step: step, what: what)

  def progress(%{shown_state: state, current_step_name: step}) when is_binary(step),
    do: at(state, step)

  def progress(_run), do: ""

  defp at(:held, _step), do: gettext("waits its turn")
  defp at(:wait, step), do: gettext("waits at \"{$step}\"", step: step)
  defp at(:budget, step), do: gettext("held by a budget at \"{$step}\"", step: step)
  defp at(:timer, step), do: gettext("waits at \"{$step}\"", step: step)
  defp at(:stopped, step), do: gettext("stopped at \"{$step}\"", step: step)
  defp at(:fail, step), do: gettext("failed at \"{$step}\"", step: step)
  defp at(_running, step), do: gettext("at \"{$step}\"", step: step)

  @doc """
  A moment as a head says it: its time when it is today, "09:41", else `day_at/3`; in `zone` when
  given, as `day_at/3` says it.
  """
  @spec clock(DateTime.t(), DateTime.t(), String.t() | nil) :: String.t()
  def clock(%DateTime{} = at, now \\ DateTime.utc_now(), zone \\ nil) do
    at = local(at, zone)
    now = local(now, zone)

    case Date.diff(DateTime.to_date(now), DateTime.to_date(at)) do
      0 -> Calendar.strftime(at, "%H:%M")
      _older -> day_at(at, now, zone)
    end
  end

  @doc "A moment as `clock/3` says it on the clock of `site_id`."
  @spec clock_of(DateTime.t(), String.t()) :: String.t()
  def clock_of(%DateTime{} = at, site_id),
    do: clock(at, DateTime.utc_now(), RunList.zone(site_id))

  @doc """
  A moment as the design says it: "today at 09:41", "yesterday at 18:02", "Oct 2 at 07:15".

  `zone` is the time zone the words are said in (the site's, `MishkaAutomation.Run.List.zone/1`);
  both `at` and `now` move into it, so "today" is the site's today. Without it, `at` and `now` are
  said on the clock of the page (`MishkaAutomation.SiteClock`), or in another zone they already carry.
  """
  @spec day_at(DateTime.t(), DateTime.t(), String.t() | nil) :: String.t()
  def day_at(%DateTime{} = at, now \\ DateTime.utc_now(), zone \\ nil) do
    at = local(at, zone)
    now = local(now, zone)
    time = Calendar.strftime(at, "%H:%M")

    case Date.diff(DateTime.to_date(now), DateTime.to_date(at)) do
      0 ->
        gettext("today at {$time}", time: time)

      1 ->
        gettext("yesterday at {$time}", time: time)

      _older ->
        gettext("{$date} at {$time}",
          date: Localized.date(at, :MMMd, time_zone: zone),
          time: time
        )
    end
  end

  @doc "`at` in `zone`, or on the clock of the page when no zone is given (`MishkaAutomation.SiteClock`)."
  @spec local(DateTime.t(), String.t() | nil) :: DateTime.t()
  def local(%DateTime{} = at, nil), do: SiteClock.local(at)
  def local(%DateTime{} = at, zone), do: SiteClock.shift(at, zone)

  @doc ~s(A day as a short history says it: "today 09:41", "yesterday 18:02", "Oct 21".)
  @spec day(DateTime.t(), DateTime.t()) :: String.t()
  def day(%DateTime{} = at, now \\ DateTime.utc_now()) do
    at = SiteClock.local(at)
    now = SiteClock.local(now)
    time = Calendar.strftime(at, "%H:%M")

    case Date.diff(DateTime.to_date(now), DateTime.to_date(at)) do
      0 -> gettext("today {$time}", time: time)
      1 -> gettext("yesterday {$time}", time: time)
      _older -> Localized.date(at, :MMMd)
    end
  end

  @doc """
  How long the run took, or has taken so far when it has not finished: "246 ms", "45s", "1m 5s",
  "2h 30m", "3d 4h".
  """
  @spec duration(map(), DateTime.t()) :: String.t()
  def duration(run, now \\ DateTime.utc_now())

  def duration(%{inserted_at: %DateTime{} = start} = run, now) do
    finish = Map.get(run, :finished_at) || now

    finish |> DateTime.diff(start, :millisecond) |> max(0) |> took()
  end

  def duration(_run, _now), do: ""

  @doc "How long `ms` milliseconds are, in the words of `duration/2`."
  @spec took(non_neg_integer()) :: String.t()
  def took(ms) when ms < 1000, do: gettext("{$n} ms", n: ms)
  def took(ms), do: ms |> div(1000) |> span()

  defp span(seconds) when seconds < 60, do: "#{seconds}s"
  defp span(seconds) when seconds < 3600, do: "#{div(seconds, 60)}m #{rem(seconds, 60)}s"

  defp span(seconds) when seconds < 86_400,
    do: "#{div(seconds, 3600)}h #{div(rem(seconds, 3600), 60)}m"

  defp span(seconds), do: "#{div(seconds, 86_400)}d #{div(rem(seconds, 86_400), 3600)}h"
end
