# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.TemplatesTest.Shop do
  @moduledoc false
  use MishkaInstaller.Event.Hook, event: "automation:bots:templates", initial: %{priority: 90}

  @impl true
  def call(%{templates: templates} = data) do
    ours = [
      %{
        key: "shop_answers",
        label: "Order questions",
        summary: "Answers where an order is.",
        name: "Order helper",
        job: "Answers where an order is.",
        tools: ["runs.recent", "no.such_tool", "knowledge.search"]
      },
      %{key: "triage", label: "Another", summary: "Taken.", name: "Another", job: "None."},
      %{key: "No key", label: "", summary: "", name: "", job: ""},
      :nothing,
      %{
        key: "shop_team",
        kind: :team,
        label: "Shop",
        summary: "A shop's desk.",
        name: "Shop desk",
        job: "Answers what buyers ask.",
        lead: "shop_answers",
        members: ["shop_answers"],
        rules: ["Never promise a date."]
      }
    ]

    {:reply, %{data | templates: templates ++ ours}}
  end
end

defmodule MishkaAutomation.Bots.TemplatesTest do
  @moduledoc """
  What a bot or a team starts from (#38, #59, `MishkaAutomation.Bots.Templates`): Automation's own are whole, a plugin
  adds its own, a broken one is left out, nobody gives a bot a tool they may not use, and a team is made with its members
  and its rules or not at all.
  """
  # A plugin's hook and the desk's provider are the node's.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog
  import MishkaAutomation.Test.BotDesk

  alias MishkaAutomation.{Bot, BotTeam, Scope}
  alias MishkaAutomation.Bots.{Body, Rules, Templates}
  alias MishkaAutomation.Bots.TemplatesTest.Shop
  alias MishkaAutomation.TriggerType.Schedule

  setup :site
  setup :automation_site
  setup :desk

  defp make(ctx, params, person) do
    told = %{name: "Desk", job: "Answers questions.", lead_name: "Lead", cap: 20}
    Scope.create(BotTeam, :create, Map.merge(told, params), person, ctx.site.id)
  end

  defp bots(ctx), do: Ash.read!(Bot, tenant: ctx.site.id, authorize?: false)

  test "each of Automation's own is a template, and a team names bots that are there", ctx do
    bots = Templates.all(:bot, ctx.site.id)
    teams = Templates.all(:team, ctx.site.id)
    keys = Enum.map(bots, & &1.key)

    assert ~w(triage watcher digest) -- keys == []
    assert Enum.map(teams, & &1.key) == ~w(newsroom support)

    for team <- teams, do: assert([team.lead | team.members] -- keys == [])

    for %{tools: tools, schedule: cron} <- bots do
      assert Templates.may_have(tools, ctx.admin, ctx.site.id) == tools
      if cron, do: assert(%DateTime{} = Schedule.next_at(%{"cron" => cron}, DateTime.utc_now()))
    end
  end

  test "a plugin adds its own; one that is none is left out, and the first of a key stands",
       ctx do
    :ok = plug_in("automation:bots:templates", Shop)

    log =
      capture_log(fn ->
        bots = Templates.all(:bot, ctx.site.id)
        assert Enum.any?(bots, &(&1.key == "shop_answers"))
        assert [%{name: "Triage bot"}] = Enum.filter(bots, &(&1.key == "triage"))
        refute Enum.any?(bots, &(&1.key == "No key"))
      end)

    assert log =~ "No key"
    assert %{kind: :team} = Templates.named(:team, "shop_team", ctx.site.id)
    assert nil == Templates.named(:bot, "shop_team", ctx.site.id)
    assert nil == Templates.named(:bot, "", ctx.site.id)
  end

  test "a tool nobody knows, or that its maker may not use, is left out", ctx do
    :ok = plug_in("automation:bots:templates", Shop)
    template = Templates.named(:bot, "shop_answers", ctx.site.id)
    maker = person!(ctx, ["admin:dashboard:automation:bots:write"])

    assert %{tools: ["knowledge.search"]} = Templates.facts(template, ctx.admin, ctx.site.id)
    assert %{tools: []} = Templates.facts(template, maker, ctx.site.id)

    {:ok, _team} = make(ctx, %{from: "shop_team", members: ["shop_answers"]}, maker)
    assert [[], []] == ctx |> bots() |> Enum.map(&Body.tools/1)
  end

  test "a team is made with its members and its rules, and an unknown one is passed over", ctx do
    members = ["checker", "checker", "nobody"]
    {:ok, team} = make(ctx, %{from: "newsroom", members: members, level: 1}, ctx.admin)

    assert ["Fact checker", "Lead"] == ctx |> bots() |> Enum.map(& &1.name) |> Enum.sort()
    assert Enum.all?(bots(ctx), &(&1.team_id == team.id and &1.level == 1))
    assert length(Rules.all(team)) == 2

    {:ok, plain} = make(ctx, %{from: "nobody", name: "Plain"}, ctx.admin)
    assert [] == Rules.all(plain)
  end

  test "one member that cannot be made makes no team", ctx do
    :ok = plug_in("automation:bots:templates", Shop)
    foreign = person!(ctx, ["admin:dashboard:automation:bots"])

    assert {:error, _refused} = make(ctx, %{from: "support", members: ["answerer"]}, foreign)
    assert [] == bots(ctx)
  end
end
