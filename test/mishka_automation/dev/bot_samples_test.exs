# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.BotSamplesTest do
  @moduledoc """
  The dev seed's bots (`MishkaAutomation.Dev.BotSamples`): what the pages of Bots and the practice chat show after it,
  with no model asked, on one site alone, and once.
  """
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin, only: [serve_localhost!: 1]

  require Ash.Query

  alias MishkaAutomation.{Bot, BotItem, BotTeam, ChannelIdentity, ChannelRoom, StepRun, Wait}
  alias MishkaAutomation.Dev.BotSamples
  alias MishkaAutomation.Hooks.Seed

  setup :serve_localhost!
  setup ctx, do: Map.put(ctx, :master, create_user_with_permissions!(["*"], site_id: nil))

  defp all(resource, site, load \\ []),
    do:
      Ash.read!(resource,
        tenant: site.id,
        authorize?: false,
        load: load,
        page: false,
        action: :read
      )

  test "a site gets a team, its bots, mailboxes with a card that waits, and a chat with people",
       ctx do
    assert %{bots: ["Shop lead", "Refund checker", "Page helper"], chat: true} =
             BotSamples.seed(ctx.site.id, ctx.master, chat?: true)

    assert [%{name: "Shop desk"} = team] = all(BotTeam, ctx.site)
    assert [_lead, _checker, _helper] = all(Bot, ctx.site)

    items = all(BotItem, ctx.site, [:asks])

    assert %{state: :taken, asks: true} = Enum.find(items, &(&1.text =~ "Order 1042"))
    assert %{put_off_by: :person} = Enum.find(items, &(&1.text =~ "spring sale"))
    assert %{state: :closed} = Enum.find(items, &(&1.text =~ "table for lunch"))
    assert %{state: :waiting, wake: false} = Enum.find(items, &(&1.text =~ "old shop"))
    assert %{state: :person, guest_name: "Mona Lindqvist"} = Enum.find(items, & &1.guest)

    assert [%{state: :open}] = Wait |> Ash.Query.filter(kind == :decision) |> all(ctx.site)
    assert [%{user_id: _lena}, %{user_id: _jonas}] = linked(ctx.site)

    assert [:direct, :direct, :group] =
             ChannelRoom |> all(ctx.site) |> Enum.map(& &1.kind) |> Enum.sort()

    assert ChannelRoom |> all(ctx.site) |> Enum.all?(&(&1.team_id == team.id))

    # Nothing asked a model: the one step that began waits for its card.
    refute Enum.any?(all(StepRun, ctx.site), &(&1.state in [:succeeded, :failed]))
  end

  test "a second run adds nothing, and the chat is made once a server is there", ctx do
    assert %{bots: [_, _, _], chat: false} = BotSamples.seed(ctx.site.id, ctx.master)
    assert %{bots: [], chat: true} = BotSamples.seed(ctx.site.id, ctx.master, chat?: true)
    count = length(all(BotItem, ctx.site))
    assert %{bots: [], chat: false} = BotSamples.seed(ctx.site.id, ctx.master, chat?: true)

    assert count == length(all(BotItem, ctx.site))
    assert [_one] = all(BotTeam, ctx.site)
  end

  test "the installer's part makes them on its site alone", ctx do
    other = create_site!()

    payload = %{
      key: "mishka_automation",
      part: "bots",
      site_id: ctx.site.id,
      users: [ctx.master],
      reports: []
    }

    assert {:reply, %{reports: [%{bots: [_, _, _]}]}} = Seed.call(payload)
    assert [] = all(BotTeam, other)
    assert {:reply, %{reports: [%{error: :no_master}]}} = Seed.call(%{payload | users: []})
  end

  defp linked(site),
    do: ChannelIdentity |> Ash.Query.filter(not is_nil(user_id)) |> all(site)
end
