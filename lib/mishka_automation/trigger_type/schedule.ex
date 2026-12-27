# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerType.Schedule do
  @moduledoc """
  The core trigger type `schedule`: a cron line in the site's time zone, or in one of its own
  (`MishkaAutomation.Workflow.Trigger.Schedule`, `MishkaAutomation.SiteClock.schedule_zone/2`),
  fired by `MishkaAutomation.Trigger`'s `:tick` (`MishkaAutomation.Triggers.Clock`), with what to
  do about the times the server missed (`missed`: `once`, `skip`, `each`).
  """
  use MishkaAutomation.TriggerType,
    key: "schedule",
    label: "On a schedule",
    summary: "Every hour, every night, or a cron line.",
    settings: MishkaAutomation.Workflow.Trigger.Schedule,
    icon: "clock",
    started_by: :schedule,
    source: "schedule",
    example: "0 2 * * *"

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.SiteClock

  @weekdays ~w(0 1 2 3 4 5 6 7)

  @impl true
  def asked_by, do: "cron, timer, interval, every day, every hour, at a time"

  @impl true
  def gives,
    do: [
      %{
        name: "since",
        doc:
          gettext(
            "When it last ran, for a step that reads only what is new; a day before for its first run."
          )
      },
      %{name: "scheduled_for", doc: gettext("The time it was due.")}
    ]

  @impl true
  def title(%{"cron" => cron}) when is_binary(cron),
    do: cron |> String.split(" ", trim: true) |> words(cron)

  def title(_settings), do: gettext("On a schedule")

  defp words(["*", "*", "*", "*", "*"], _cron), do: gettext("Every minute")
  defp words(["0", "*", "*", "*", "*"], _cron), do: gettext("Every hour")

  defp words(["*/" <> step, "*", "*", "*", "*"], cron) do
    case Integer.parse(step) do
      {minutes, ""} when minutes in 2..59 -> gettext("Every {$n} minutes", n: minutes)
      _other -> words(:cron, cron)
    end
  end

  defp words([minute, hour, "*", "*", "*"], cron) do
    case {clock(hour, minute), Integer.parse(hour)} do
      {nil, _hour} -> words(:cron, cron)
      {at, {h, ""}} when h < 5 -> gettext("Every night at {$at}", at: at)
      {at, _hour} -> gettext("Every day at {$at}", at: at)
    end
  end

  defp words([minute, hour, "*", "*", day], cron) when day in @weekdays do
    case clock(hour, minute) do
      nil -> words(:cron, cron)
      at -> gettext("Every {$day} at {$at}", day: day_name(day), at: at)
    end
  end

  defp words(_fields, cron), do: gettext("On a schedule: {$cron}", cron: cron)

  @doc "The time a cron line's hour and minute name, `09:30`; nil when they name more than one."
  @spec clock(String.t() | integer(), String.t() | integer()) :: String.t() | nil
  def clock(hour, minute) do
    with {h, ""} when h in 0..23 <- Integer.parse("#{hour}"),
         {m, ""} when m in 0..59 <- Integer.parse("#{minute}") do
      :io_lib.format("~2..0B:~2..0B", [h, m]) |> to_string()
    else
      _not_one_time -> nil
    end
  end

  @doc "The name of a cron line's weekday, `0` and `7` being Sunday."
  @spec day_name(String.t()) :: String.t()
  def day_name("1"), do: gettext("Monday")
  def day_name("2"), do: gettext("Tuesday")
  def day_name("3"), do: gettext("Wednesday")
  def day_name("4"), do: gettext("Thursday")
  def day_name("5"), do: gettext("Friday")
  def day_name("6"), do: gettext("Saturday")
  def day_name(_sunday), do: gettext("Sunday")

  @impl true
  def code(%{"cron" => cron} = settings, context),
    do: "#{cron} · #{SiteClock.schedule_zone(settings, site(context))}"

  def code(_settings, _context), do: ""

  defp site(%{trigger: %{site_id: site_id}}), do: site_id
  defp site(_context), do: nil

  @impl true
  def next_at(%{"cron" => cron} = settings, from),
    do: MishkaAutomation.Triggers.Clock.next(cron, settings["timezone"], from)

  def next_at(_settings, _from), do: nil
end
