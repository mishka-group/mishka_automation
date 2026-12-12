# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Sample do
  @moduledoc """
  The site's spend that nothing in Automation records yet, drawn with the design's sample values
  (`develop/mishka_automation_design`, the board Trust) on the pages that still show it (the
  Overview's spend tile, a person's budget), each marked with the "Sample" chip
  (`MishkaAutomationWeb.Components.sample_chip/1`). The Trust page shows no sample since #168:
  budgets, bots and spend come back there once they are real. The days they name are counted from
  today, so a sample never shows a stale date.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Routes

  @doc """
  `socket` with a toast saying budgets come with the AI steps and the site's limits hold every run
  until then, with a link to the limits: what a budget button does before budgets are stored.
  """
  @spec budgets_later(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def budgets_later(socket) do
    text =
      gettext("Budgets come with the AI steps. Until they do, the site's limits hold every run.")

    MishkaGervaz.Toast.push(socket, :info, text,
      navigate: Routes.settings_path("limits"),
      link_label: gettext("Open the limits"),
      ms: 7000
    )
  end

  @doc """
  The site's spend this month, the month of `today`: what was spent, the site budget, the
  forecast, the daily limit and one bar a day (`%{h: px, tone: :past | :over | :today | :ahead,
  tip: ...}`).
  """
  # TODO: read the spend from the usage rows of the AI steps plugin and the site budget from its settings
  @spec month(Date.t()) :: map()
  def month(today \\ Date.utc_today()) do
    first = Date.beginning_of_month(today)
    last = Date.end_of_month(today)

    %{
      used: 412.60,
      cap: 600,
      forecast: gettext("On track for $571 by %{day}", day: day(last)),
      limit: gettext("daily limit $20"),
      start: day(first),
      today: gettext("today, %{day}", day: day(today)),
      end: day(last),
      days: days(first, today.day - 1, Date.days_in_month(today))
    }
  end

  defp days(first, today, count) do
    {days, _seed} =
      Enum.map_reduce(0..(count - 1), 7, fn index, seed ->
        seed = rem(seed * 48_271, 2_147_483_647)
        value = day_value(index, today, 22 + rem(seed, 40))
        {bar(Date.add(first, index), index, today, value), seed}
      end)

    days
  end

  defp day_value(index, today, _value) when index == today - 3, do: 78
  defp day_value(today, today, _value), do: 48
  defp day_value(_index, _today, value), do: value

  defp bar(date, index, today, value) when index < today do
    over = index == today - 3

    tip =
      if over,
        do:
          gettext("%{day}: $%{spent}, over the daily limit", day: day(date), spent: spent(value)),
        else: gettext("%{day}: $%{spent}", day: day(date), spent: spent(value))

    %{h: value, tone: if(over, do: :over, else: :past), tip: tip}
  end

  defp bar(_date, today, today, value),
    do: %{h: value, tone: :today, tip: gettext("Today, so far")}

  defp bar(date, _index, _today, _value), do: %{h: 6, tone: :ahead, tip: day(date)}

  defp spent(value), do: :erlang.float_to_binary(value / 3.9, decimals: 2)

  defp day(date), do: Calendar.strftime(date, "%-d %b")

  @doc ~s(An amount in dollars: "$412.60", or "$600" with `decimals` 0.)
  @spec money(number(), 0 | 2) :: String.t()
  def money(value, decimals \\ 2)
  def money(value, 0), do: "$" <> Integer.to_string(round(value))
  def money(value, 2), do: "$" <> :erlang.float_to_binary(:erlang.float(value), decimals: 2)
end
