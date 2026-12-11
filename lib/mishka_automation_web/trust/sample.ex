# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Sample do
  @moduledoc """
  The parts of Trust and budgets (#37) that nothing in Automation records yet, drawn with the
  design's sample values (`develop/mishka_automation_design`, the board Trust): the bots on each
  level, and the budgets and their spend. Each function says what makes it real; the page reads
  everything else (the levels, the requests to go up and the ledger from
  `MishkaAutomationWeb.Trust.Page`; what each level may do, the risk classes and the blocklist from
  `MishkaAutomationWeb.Trust.Rules`), and marks every block drawn from here with the "Sample" chip
  (`MishkaAutomationWeb.Components.sample_chip/1`). The days they name are counted from today, so
  a sample never shows a stale date.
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

  @doc "How many bots stand on each level."
  # TODO: count the bots on each level once Automation has bots
  @spec bots() :: %{pos_integer() => non_neg_integer()}
  def bots, do: %{1 => 3, 2 => 5, 3 => 3, 4 => 1}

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

  @doc """
  The budgets, each `%{key, kind, name, icon, tone, used, cap, warn, link}`: a workflow's, a
  project's, a team's of bots and a person's. `link` is where its arrow goes, nil for none.
  """
  # TODO: read the budgets from the AI steps plugin once budgets are stored and checked before every model call
  @spec budgets() :: [map()]
  def budgets do
    [
      budget("fix-an-issue", :workflow, gettext("Fix an issue"), "git", :blue, 38.20, 60),
      budget(
        "publish-post",
        :workflow,
        gettext("Publish a post from a URL"),
        "flow",
        :info,
        14.60,
        40
      ),
      budget(
        "engineering",
        :project,
        gettext("Engineering, a project"),
        "folder",
        :blue,
        131.80,
        150
      ),
      budget("support", :team, gettext("Support desk, a team of bots"), "bot", :ok, 5.20, 20),
      budget("release", :team, gettext("Release crew, a team of bots"), "bot", :warn, 13.00, 13),
      budget("sara", :person, gettext("Sara Klein, a person"), "user", :info, 118.40, 150),
      budget("weekly-audit", :workflow, gettext("Weekly site audit"), "search", :warn, 1.86, 10),
      budget("content", :project, gettext("Content, a project"), "folder", :ok, 96.40, 160)
    ]
  end

  defp budget(key, kind, name, icon, tone, used, cap),
    do: %{
      key: key,
      kind: kind,
      name: name,
      icon: icon,
      tone: tone,
      used: used,
      cap: cap,
      warn: 80
    }

  @doc "Today so far, up to the hour of `now`: the spend, the daily limit, the note under it and the 24 hours' bars."
  # TODO: read today's spend by the hour from the usage rows of the AI steps plugin
  @spec today(DateTime.t()) :: map()
  def today(now \\ DateTime.utc_now()) do
    hours = [
      0.08,
      0.05,
      0.31,
      0.04,
      0.03,
      0.06,
      0.12,
      0.58,
      0.94,
      2.86,
      1.42,
      1.61,
      1.18,
      3.07,
      1.85
    ]

    last = now.hour

    bars =
      for index <- 0..23 do
        case index <= last do
          false ->
            %{h: 5, tone: :ahead, tip: hour(index)}

          true ->
            value = Enum.at(hours, rem(index, length(hours)))

            %{
              h: max(4, round(value * 24)),
              tone: if(index == last, do: :today, else: :past),
              tip: hour(index) <> ": " <> money(value)
            }
        end
      end

    %{
      used: 14.20,
      cap: 20,
      note:
        ngettext(
          "71% of the daily limit, with 1 hour to go",
          "71% of the daily limit, with %{count} hours to go",
          24 - last
        ),
      hours: bars,
      spenders: [
        %{
          name: gettext("Fix an issue"),
          note: gettext("3 runs with a coding agent"),
          value: 4.10
        },
        %{name: gettext("Comment moderation"), note: gettext("310 runs"), value: 1.24},
        %{name: gettext("Publish a post from a URL"), note: gettext("6 runs"), value: 1.14},
        %{name: gettext("Release crew"), note: gettext("before it was held"), value: 0.96},
        %{name: gettext("Everything else"), note: gettext("3,990 runs"), value: 6.76}
      ]
    }
  end

  defp hour(index), do: String.pad_leading(to_string(index), 2, "0") <> ":00"

  @doc "The spend of this month by model: name, spend, calls, what it is used for, colour."
  # TODO: read the spend by model from the usage rows and the prices of the model providers
  @spec models() :: [map()]
  def models do
    [
      model(
        "sonnet",
        gettext("Claude Sonnet 5.5"),
        171.40,
        gettext("48,210 calls"),
        gettext("Drafts, plans and most AI steps"),
        "#5b57d6"
      ),
      model(
        "opus",
        gettext("Claude Opus 5.5"),
        84.20,
        gettext("3,904 calls"),
        gettext("Judges and hard plans"),
        "#17161a"
      ),
      model(
        "haiku",
        gettext("Claude Haiku 5.5"),
        42.50,
        gettext("96,440 calls"),
        gettext("Tags, routing and moderation"),
        "#8b87ea"
      ),
      model(
        "tools",
        gettext("Tools that cost money"),
        84.30,
        gettext("21,300 calls"),
        gettext("Search, fetch and outside services"),
        "#3d55b8"
      ),
      model(
        "agents",
        gettext("Coding agents"),
        30.20,
        gettext("41 jobs"),
        gettext("Claude Code on the server"),
        "#1f9d6b"
      )
    ]
  end

  defp model(key, name, value, calls, note, color),
    do: %{key: key, name: name, value: value, calls: calls, note: note, color: color}

  @doc ~s(An amount in dollars: "$412.60", or "$600" with `decimals` 0.)
  @spec money(number(), 0 | 2) :: String.t()
  def money(value, decimals \\ 2)
  def money(value, 0), do: "$" <> Integer.to_string(round(value))
  def money(value, 2), do: "$" <> :erlang.float_to_binary(:erlang.float(value), decimals: 2)
end
