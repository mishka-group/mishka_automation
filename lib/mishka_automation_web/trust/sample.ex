# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Sample do
  @moduledoc """
  The parts of Trust and budgets (#37) that nothing in Automation records yet, drawn with the
  design's sample values (`develop/mishka_automation_design`, the board Trust): the bots on each
  level, what each kind of step does at each level and the risk classes, the budgets and their
  spend, and the rules blocked at run time. Each function says what makes it real; the page reads
  everything else (the levels, the requests to go up and the ledger) from
  `MishkaAutomationWeb.Trust.Page`, and marks every block drawn from here with the "Sample" chip
  (`MishkaAutomationWeb.Components.sample_chip/1`). The days they name are counted from today, so
  a sample never shows a stale date.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "How many bots stand on each level."
  # TODO: count the bots on each level once Automation has bots
  @spec bots() :: %{pos_integer() => non_neg_integer()}
  def bots, do: %{1 => 3, 2 => 5, 3 => 3, 4 => 1}

  @doc """
  What runs alone and what waits: each kind of step, its tone and icon, what it does at each level
  (`:run`, `:wait`, `:unsure`, `:after`), what counts as it, its tools and its calls this month.
  """
  # TODO: read the kinds from the engine's level gate and the calls from the step records once steps carry a risk class
  @spec kinds() :: [map()]
  def kinds do
    [
      %{
        key: "read",
        name: gettext("Read"),
        eg: gettext("search, fetch, list"),
        icon: "eye",
        tone: :ok,
        cells: [:wait, :run, :run, :after],
        doc:
          gettext(
            "It only looks. Nothing on the site or outside changes, so a wrong read costs a little money and nothing else."
          ),
        tools: ["knowledge.search", "web.fetch", "blog.read_posts", "shop.find_order"],
        month: gettext("212,400 calls this month, none refused")
      },
      %{
        key: "undo",
        name: gettext("Change it can undo"),
        eg: gettext("save a draft, add a tag"),
        icon: "edit",
        tone: :blue,
        cells: [:wait, :run, :run, :after],
        doc:
          gettext(
            "It writes inside the CMS, and the old state is kept as a version. An undo brings it back."
          ),
        tools: ["blog.create_post (as a draft)", "blog.add_tag", "media.pick_image"],
        month: gettext("18,300 calls this month, 41 undone")
      },
      %{
        key: "outside",
        name: gettext("Outside action"),
        eg: gettext("send a message, open a pull request"),
        icon: "send",
        tone: :info,
        cells: [:wait, :wait, :unsure, :after],
        doc:
          gettext(
            "It leaves the site: a message, an email, a pull request. Other people see it, so it cannot be taken back quietly."
          ),
        tools: ["chat.reply", "github.open_pull_request", "helpdesk.reply"],
        month: gettext("6,120 calls this month, 388 asked a person first")
      },
      %{
        key: "permanent",
        name: gettext("Permanent change"),
        eg: gettext("publish, merge, send money back"),
        icon: "warn",
        tone: :warn,
        cells: [:wait, :wait, :unsure, :after],
        doc:
          gettext(
            "It cannot be undone, or undoing it is costly: a published post, a merged branch, a refund."
          ),
        tools: ["blog.publish", "shop.refund", "github.merge"],
        month: gettext("1,940 calls this month, 512 asked a person first")
      },
      %{
        key: "failed",
        name: gettext("After a failed check"),
        eg: gettext("any step, any kind"),
        icon: "beaker",
        tone: :bad,
        cells: [:wait, :wait, :wait, :wait],
        doc:
          gettext(
            "When a check on the step before failed, or could not give a verdict, the next step waits for a person at every level."
          ),
        tools: [],
        month: gettext("74 times this month")
      }
    ]
  end

  @doc "The risk classes, which wait for a person at every level: name, what it covers, times asked this month."
  # TODO: read the risk classes from the plugins that bring the tools, and the times asked from the cards
  @spec risks() :: [map()]
  def risks do
    [
      %{
        key: "sign-in",
        name: gettext("Sign-in"),
        text:
          gettext("Anything that reads or changes a password, a session or a way to sign in."),
        asked: 3
      },
      %{
        key: "payments",
        name: gettext("Payments"),
        text: gettext("Charges, refunds and payout settings."),
        asked: 27
      },
      %{
        key: "migrations",
        name: gettext("Migrations"),
        text: gettext("A change to the shape of the database."),
        asked: 1
      },
      %{
        key: "production",
        name: gettext("Production"),
        text: gettext("A deploy, or a setting of the live server."),
        asked: 4
      },
      %{
        key: "delete",
        name: gettext("Delete"),
        text: gettext("Removing a site, a user, a page or a file for good."),
        asked: 2
      }
    ]
  end

  @doc "The rules blocked at run time at every level: the rule, its hits, why, and who tried, on days before `today`."
  # TODO: read the blocked rules and their refusals from the engine's blocklist once it records them
  @spec blocked(Date.t()) :: [map()]
  def blocked(today \\ Date.utc_today()) do
    [
      %{
        key: "deploy",
        rule: "deploy.* on production",
        hits: gettext("refused 2 times"),
        why:
          gettext(
            "A deploy to the live server is never an action of a workflow or a bot. A person does it."
          ),
        last: [
          {gettext("Release watcher asked to deploy mishka_cms 0.0.5"),
           gettext("Release crew · %{day} 16:20", day: ago(today, 3))},
          {gettext("Fix an issue asked to restart the server"),
           gettext("run #48,031 · %{day} 11:02", day: ago(today, 9))}
        ]
      },
      %{
        key: "refund",
        rule: "billing.refund above $100",
        hits: gettext("refused 5 times"),
        why:
          gettext(
            "A refund above $100 goes to a person as a card. The limit is set on the tool, not in a prompt."
          ),
        last: [
          {gettext("Refund helper asked to refund $240.00 for order 20418"),
           gettext("run #48,190 · today 13:12 · it is a card now")},
          {gettext("Refund helper asked to refund $131.50 for order 20377"),
           gettext("run #48,122 · %{day}", day: ago(today, 4))}
        ]
      },
      %{
        key: "delete",
        rule: "users.delete · sites.delete",
        hits: gettext("never tried"),
        why: gettext("No tool for this is given to any workflow or bot."),
        last: []
      },
      %{
        key: "shell",
        rule: "shell: rm -rf, git push --force",
        hits: gettext("refused 1 time"),
        why:
          gettext(
            "The coding agent works in its own branch. Commands that rewrite or remove history are refused by its sandbox."
          ),
        last: [
          {gettext("Claude Code asked to force-push agent/fix-398"),
           gettext("run #47,902 · %{day}", day: ago(today, 13))}
        ]
      }
    ]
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
  defp ago(today, days), do: today |> Date.add(-days) |> day()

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
  def money(value, 2), do: "$" <> :erlang.float_to_binary(value * 1.0, decimals: 2)
end
