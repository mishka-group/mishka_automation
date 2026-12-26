# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.ForgetTest do
  @moduledoc """
  Somebody in a chat asks to be forgotten (#22, `MishkaAutomation.Bots.Forget`), through the real door, engine and queue
  against the practice chat: no row of the site holds their words, their name or the link any more, everybody else's stay,
  and they are told so.
  """

  # serve_localhost!/1 caches the master site for the whole node, and a stand-in provider answers.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.BotDesk, only: [answers: 2, bot!: 1, desk: 1, now: 1]
  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{
    AgentTurn,
    BotItem,
    BotTalk,
    ChannelDelivery,
    ChannelEvent,
    ChannelIdentity,
    ChannelRoom,
    Events,
    KnowledgeSearch,
    Run,
    RunEvent,
    Scope,
    Signal,
    StepRun
  }

  alias MishkaAutomation.Bots.Wakes

  @noah %{id: "77", name: "Noah Weber"}
  @kept [
    AgentTurn,
    BotItem,
    BotTalk,
    ChannelDelivery,
    ChannelEvent,
    ChannelIdentity,
    ChannelRoom,
    KnowledgeSearch,
    Run,
    RunEvent,
    Signal,
    StepRun
  ]

  defmodule Tickets do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "automation:channel:forget", initial: %{}

    @impl true
    def call(%{external_id: "41", kept: kept} = data),
      do: {:reply, %{data | kept: kept ++ ["The shop keeps your order."]}}
  end

  setup :serve_localhost!
  setup ctx, do: %{admin: create_user_with_permissions!(["*"], site_id: ctx.site.id)}
  setup :automation_site
  setup :desk

  setup ctx do
    chat = connect_chat!(ctx)
    say(chat, "@Shop helper hello", in: group())
    drain()
    bot = bot!(ctx)
    for room <- rooms(chat), do: {:ok, _room} = arrange(room, %{bot_id: bot.id}, ctx.admin)
    %{chat: chat, bot: bot}
  end

  defp arrange(room, params, by), do: Scope.update(now(room), :arrange, params, by)

  defp asks(ctx, text, opts \\ []) do
    say(ctx.chat, text, opts)
    drain()
  end

  defp rows(resource, site_id),
    do: Ash.read!(resource, tenant: site_id, authorize?: false, page: false)

  # Where `word` stands in any row the site keeps.
  defp holds(word, site_id) do
    for resource <- @kept,
        row <- rows(resource, site_id),
        fields = Map.take(row, Enum.map(Ash.Resource.Info.attributes(resource), & &1.name)),
        inspect(fields, limit: :infinity, printable_limit: :infinity) =~ word,
        uniq: true,
        do: resource
  end

  defp told(ctx, opts \\ []), do: ctx.chat |> lines(opts) |> List.last() |> elem(1)

  test "nothing they wrote and no answer to it stays, and everybody else's does", ctx do
    link!(ctx.chat, ctx.admin)
    answers(ctx, "Marigold takes fourteen days.")
    asks(ctx, "Where is my marigold?")
    answers(ctx, "Marigold again.")
    asks(ctx, "@Shop helper My marigold?", in: group())
    answers(ctx, "Tulips are in spring.")
    asks(ctx, "@Shop helper Do you have tulips?", in: group(), as: @noah)

    assert BotItem in holds("arigold", ctx.site.id)
    assert StepRun in holds("arigold", ctx.site.id)

    asks(ctx, "/forget")

    assert holds("arigold", ctx.site.id) == []
    assert holds("Lena Fischer", ctx.site.id) == []
    assert rows(ChannelIdentity, ctx.site.id) == []
    assert BotItem in holds("ulips", ctx.site.id)
    assert ChannelEvent in holds("Noah Weber", ctx.site.id)

    assert told(ctx) =~ "What you wrote to me is deleted"

    assert %{taken_by: "bot", text: nil, from_external_id: nil} =
             ctx.chat |> events() |> List.last()
  end

  test "what the runs cost and how they ended stays, and the limits of the day hold", ctx do
    {:ok, _bot} = Scope.update(now(ctx.bot), :edit, %{guest_a_day: 1}, ctx.admin)
    answers(ctx, "Fourteen days.")
    asks(ctx, "How long does a refund take?")
    [run] = rows(Run, ctx.site.id)

    asks(ctx, "Forget me.")
    assert %{state: :succeeded, reason: nil} = after_it = now(run)
    assert after_it.finished_at == run.finished_at
    assert Wakes.woke_today(ctx.bot) == 1

    asks(ctx, "And for shoes?")

    assert [%{state: :answered}, %{state: :failed, limit: :guest}] =
             Enum.sort_by(rows(BotItem, ctx.site.id), & &1.id)
  end

  test "a wake that still goes for them is stopped, and its item goes a day later", ctx do
    say(ctx.chat, "Where is my marigold?")
    event = ctx.chat |> events() |> List.last()

    %{state: :told} =
      event
      |> Ash.Changeset.for_update(:tell, %{},
        authorize?: false,
        tenant: ctx.site.id,
        context: %{private: %{ash_oban?: true}}
      )
      |> Ash.update!()

    [item] = rows(BotItem, ctx.site.id)
    {:ok, %{state: :taken}} = Wakes.begin(item)

    asks(ctx, "/forget")
    assert %{state: :closed, forgotten_at: %DateTime{} = at} = item = now(item)
    assert [%{state: :cancelled}] = rows(Run, ctx.site.id)
    assert holds("arigold", ctx.site.id) == []

    item
    |> Ash.Changeset.for_update(:introduced, %{}, authorize?: false, tenant: ctx.site.id)
    |> Ash.Changeset.force_change_attribute(:forgotten_at, DateTime.add(at, -2, :day))
    |> Ash.update!()

    AshOban.Test.schedule_and_run_triggers({BotItem, :sweep}, drain_queues?: true)
    assert rows(BotItem, ctx.site.id) == []
  end

  test "a plugin lets go of its own, and says what it may not", ctx do
    plug_in(Events.channel_forget(), Tickets)
    asks(ctx, "@Shop helper /forget", in: group())
    assert told(ctx, in: group()) =~ "The shop keeps your order."
  end

  test "another site's talk with the same person stays", ctx do
    other = create_site!()
    boss = create_user_with_permissions!(["*"], site_id: other.id)
    there = automation_site(%{site: other, admin: boss})
    chat = connect_chat!(there)
    say(chat, "Where is my marigold?")
    drain()

    asks(ctx, "/forget")
    assert ChannelEvent in holds("arigold", other.id)
    assert ChannelEvent in holds("Lena Fischer", other.id)
  end
end
