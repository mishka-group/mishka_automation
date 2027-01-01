# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.HowOften do
  @moduledoc """
  A schedule's cron line asked in words, in the builder's Setup of a schedule
  (`MishkaAutomation.Builder.ScheduleSetup`), in the "New workflow" form and in the trigger form:
  how often, with the day and the time where the choice has them, or a cron line of one's own.

  | How often | Asks | Cron line |
  |---|---|---|
  | `15m`, `hour` | nothing more | `*/15 * * * *`, `0 * * * *` |
  | `day` | `at` | `0 9 * * *` |
  | `week` | `weekday`, `at` | `0 9 * * 1` |
  | `cron` | the line | as typed |

  The draft keeps the cron line alone: `asked/1` reads the choices from it and `kept/1` writes it
  from them.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Shapes, SiteClock}
  alias MishkaAutomation.Triggers.Clock
  alias MishkaAutomation.TriggerType.Schedule
  alias MishkaAutomationWeb.FormState
  alias MishkaCmsCore.Localized

  @asks ~w(how_often weekday at)
  @at "02:00"
  @weekday "1"

  @doc """
  `settings` with the choices their cron line was made from; as they are without a line, and for
  ones that hold the choices already.

      iex> MishkaAutomation.Triggers.HowOften.asked(%{"cron" => "30 9 * * 1"})
      %{"cron" => "30 9 * * 1", "how_often" => "week", "weekday" => "1", "at" => "09:30"}

      iex> MishkaAutomation.Triggers.HowOften.asked(%{"cron" => "*/5 8-17 * * *"})
      %{"cron" => "*/5 8-17 * * *", "how_often" => "cron"}
  """
  @spec asked(map() | nil) :: map()
  def asked(settings) do
    case Shapes.to_data(settings || %{}) do
      %{"how_often" => _picked} = settings ->
        settings

      %{"cron" => cron} = settings when is_binary(cron) and cron != "" ->
        cron |> String.split(" ", trim: true) |> choices() |> Map.merge(settings)

      settings ->
        settings
    end
  end

  defp choices(["*/15", "*", "*", "*", "*"]), do: %{"how_often" => "15m"}
  defp choices(["0", "*", "*", "*", "*"]), do: %{"how_often" => "hour"}

  defp choices([minute, hour, "*", "*", day]) do
    case {Schedule.clock(hour, minute), day} do
      {nil, _day} ->
        %{"how_often" => "cron"}

      {at, "*"} ->
        %{"how_often" => "day", "at" => at}

      {at, <<number>>} when number in ?0..?7 ->
        %{"how_often" => "week", "weekday" => sunday(day), "at" => at}

      _other_days ->
        %{"how_often" => "cron"}
    end
  end

  defp choices(_fields), do: %{"how_often" => "cron"}

  defp sunday("7"), do: "0"
  defp sunday(day), do: day

  @doc """
  What a form sent, with a day and a time where its choice asks one it has not sent yet, as they stood
  in the form (`was`) or the usual ones, and the line `was` made where a line of one's own is picked.

      iex> MishkaAutomation.Triggers.HowOften.filled(%{"how_often" => "week", "at" => "09:00"})
      %{"how_often" => "week", "at" => "09:00", "weekday" => "1"}

      iex> was = %{"how_often" => "day", "at" => "09:00"}
      iex> MishkaAutomation.Triggers.HowOften.filled(%{"how_often" => "cron"}, was)
      %{"how_often" => "cron", "cron" => "0 9 * * *"}
  """
  @spec filled(map(), map()) :: map()
  def filled(typed, was \\ %{})

  def filled(%{"how_often" => "day"} = typed, was), do: with_choice(typed, "at", was["at"] || @at)

  def filled(%{"how_often" => "week"} = typed, was) do
    typed
    |> with_choice("at", was["at"] || @at)
    |> with_choice("weekday", was["weekday"] || @weekday)
  end

  def filled(%{"how_often" => "cron", "cron" => _line} = typed, _was), do: typed

  def filled(%{"how_often" => "cron"} = typed, was),
    do: Map.put(typed, "cron", was |> filled() |> line() || "")

  def filled(typed, _was), do: typed

  defp with_choice(typed, key, value),
    do: Map.update(typed, key, value, &if(filled?(&1), do: &1, else: value))

  defp filled?(value), do: value not in [nil, ""]

  @doc """
  The settings to keep: the cron line of the choices, and no choice.

      iex> MishkaAutomation.Triggers.HowOften.kept(%{"how_often" => "day", "at" => "09:30"})
      %{"cron" => "30 9 * * *"}
  """
  @spec kept(map()) :: map()
  def kept(settings) do
    rest = Map.drop(settings, @asks)

    case settings |> filled() |> line() do
      nil -> rest
      line -> Map.put(rest, "cron", line)
    end
  end

  defp line(%{"how_often" => "15m"}), do: "*/15 * * * *"
  defp line(%{"how_often" => "hour"}), do: "0 * * * *"

  defp line(%{"how_often" => how_often} = settings) when how_often in ["day", "week"] do
    day = if how_often == "week", do: settings["weekday"], else: "*"

    with [hour, minute] <- settings["at"] |> to_string() |> String.split(":"),
         at when is_binary(at) <- Schedule.clock(hour, minute) do
      "#{String.to_integer(minute)} #{String.to_integer(hour)} * * #{day}"
    else
      _no_time -> settings["cron"]
    end
  end

  defp line(settings), do: settings["cron"]

  @doc """
  The cron line of a form's `answers` (`how_often`, `weekday`, `at`, `cron`, by atom or string):
  every night at 02:00 when they name none.

      iex> MishkaAutomation.Triggers.HowOften.cron(%{how_often: "week", weekday: "5", at: "09:30"})
      "30 9 * * 5"
      iex> MishkaAutomation.Triggers.HowOften.cron(%{})
      "0 2 * * *"
  """
  @spec cron(map()) :: String.t()
  def cron(answers) do
    chosen =
      for {key, value} <- answers,
          key = to_string(key),
          key in ["cron" | @asks] and filled?(value),
          into: %{"how_often" => "day"},
          do: {key, value}

    case kept(chosen)["cron"] do
      line when is_binary(line) and line != "" -> line
      _none -> "0 2 * * *"
    end
  end

  @doc """
  The settings of a schedule as the form of `state` has them now, for `note/1`; `often` is what "How
  often" stands on until it is changed.
  """
  @spec chosen(map(), String.t()) :: map()
  def chosen(state, often \\ "") do
    for key <- @asks ++ ~w(cron timezone missed),
        default = if(key == "how_often", do: often, else: ""),
        value = FormState.value(state, String.to_existing_atom(key), default),
        filled?(value),
        into: %{},
        do: {key, value}
  end

  @doc "Every quarter of an hour, `09:30`, with the time `now` when it is another one."
  @spec times(String.t() | nil) :: [String.t()]
  def times(now \\ nil) do
    quarters = for hour <- 0..23, minute <- [0, 15, 30, 45], do: Schedule.clock(hour, minute)
    [now | quarters] |> Enum.filter(&filled?/1) |> Enum.uniq() |> Enum.sort()
  end

  @doc "The days of the week, Monday first, as `{name, cron day}`."
  @spec weekdays() :: [{String.t(), String.t()}]
  def weekdays, do: Enum.map(~w(1 2 3 4 5 6 0), &{Schedule.day_name(&1), &1})

  @doc """
  The line under a schedule's `settings`, as asked: how a cron line is written while one is typed, and
  the next three times it starts, on its own clock or that of the site `site_id`.
  """
  @spec note(map(), String.t() | nil) :: String.t()
  def note(settings, site_id),
    do: help(settings) <> starts(settings |> kept() |> SiteClock.settled(site_id))

  defp help(%{"how_often" => "cron"}) do
    gettext(
      "Five fields: minute, hour, day of the month, month, weekday. 0 9 * * 1 is every Monday at 09:00, */30 8-17 * * 1-5 every half hour of a working day."
    ) <> " "
  end

  defp help(_in_words), do: ""

  defp starts(%{"cron" => cron, "timezone" => zone}) when is_binary(cron) do
    case next(cron, zone, DateTime.utc_now(), 3) do
      [] ->
        gettext("This line names no time to start at yet.")

      times ->
        gettext("Next starts ({$zone}): {$times}.",
          zone: SiteClock.zone_name(zone),
          times: Localized.list(Enum.map(times, &"#{Localized.date(&1)} #{Localized.time(&1)}"))
        )
    end
  end

  defp starts(_no_line), do: gettext("Pick how often it starts.")

  defp next(_cron, _zone, _from, 0), do: []

  defp next(cron, zone, from, left) do
    case Clock.next(cron, zone, from) do
      nil -> []
      at -> [Clock.local(at, zone) | next(cron, zone, at, left - 1)]
    end
  end
end
