# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.TurnsTest do
  @moduledoc """
  A bot's runs at once while a wake of it waits for a person (`MishkaAutomation.Resources.Changes.WakeInTurn`),
  through the real engine against the stand-in provider: the card nobody answered yet keeps no other wake
  back, and a run answered while the bot is full is neither lost nor over the limit; it goes on in its turn.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.BotDesk

  require Ash.Query

  alias MishkaAutomation.Bots.Wakes
  alias MishkaAutomation.Resources.Actions.ReleaseHeld
  alias MishkaAutomation.Resources.Changes.WakeInTurn
  alias MishkaAutomation.{Run, Wait}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Run.Parts
  alias MishkaCmsCore.Runtime.Redirect

  @redirect "runtime:redirect:create"

  setup :site
  setup :automation_site
  setup :desk

  setup ctx do
    watch_telemetry([WakeInTurn.event(), ReleaseHeld.released_event()])

    create_user_with_permissions!(["admin:dashboard:runtime:redirect"], site_id: ctx.site.id)
    bot = ctx |> bot!() |> raised!(ctx.admin)

    MishkaAutomation.give_bot_tool!(%{bot_id: bot.id, name: @redirect}, opts(ctx))
    %{bot: bot}
  end

  # A wake of the admin whose tool asks: its run waits for the card.
  defp waits_for_card!(ctx) do
    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "runtime-redirect-create",
       %{"input" => %{"from_path" => "/old-refunds", "to" => "/refunds"}}}
    )

    item = say!(ctx.bot, ctx.admin, %{text: "Point the old page to the new one.", kind: :work})
    drain()
    assert %{state: :waiting} = run(item)
    item
  end

  # A wake whose run is queued and has not begun to walk: the bot is at its one run at once.
  defp busy!(ctx) do
    item = say!(ctx.bot, ctx.admin)
    {:ok, item} = Wakes.begin(item)
    assert %{state: :queued} = run(item)
    item
  end

  defp approve!(ctx, item) do
    run_id = now(item).run_id

    Wait
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(run_id == ^run_id and kind == :decision and state == :open)
    |> Ash.read_one!(tenant: item.site_id, authorize?: false)
    |> MishkaAutomation.answer_wait!(%{"answer" => "approved"}, opts(ctx))
  end

  defp shown(item),
    do:
      Ash.load!(run(item), [:shown_state, :left_waiting], tenant: item.site_id, authorize?: false)

  test "a second person gets an answer while the first one's card waits", ctx do
    first = waits_for_card!(ctx)

    answers(ctx, "Fourteen days.")
    guest = hear!(ctx.bot)
    drain()

    assert %{state: :answered, answer: "Fourteen days.", limit: nil} = now(guest)
    assert %{state: :taken} = now(first)

    # Its card is answered while the bot has nothing else to do: it goes on at once.
    answers(ctx, "Done.")
    approve!(ctx, first)
    assert %{state: :running, turn_since: nil} = run(first)
    drain()

    assert %{state: :answered, answer: "Done."} = now(first)
    refute_received {[:mishka_cms, :automation_run, :turn_waited], _ref, _count, _meta}
  end

  test "an answered run waits its turn when the bot is busy, and goes on before what came later",
       ctx do
    first = waits_for_card!(ctx)
    second = busy!(ctx)
    approve!(ctx, first)

    assert %{state: :waiting, turn_since: %DateTime{} = since, shown_state: :held} =
             waiting = shown(first)

    assert Parts.held_text(waiting) =~ "goes on by itself"
    assert Parts.stop_text(waiting) =~ "What is done stays done"
    refute waiting.left_waiting
    assert_received {[:mishka_cms, :automation_run, :turn_waited], _ref, _count, %{run_id: id}}
    assert id == waiting.id

    # It has the next place, so whoever comes now is behind it: a guest is told, work waits.
    assert {:ok, %{state: :failed, limit: :busy}} = ctx.bot |> hear!() |> Wakes.begin()
    assert {:ok, third} = ctx.bot |> say!(ctx.admin) |> Wakes.begin()
    assert %{state: :held} = run(third)

    # No place is free yet, so a release brings nothing on.
    :ok = ReleaseHeld.release(ctx.site.id, net?: true)
    assert %{state: :waiting, turn_since: ^since} = run(first)

    for text <- ["Second.", "First.", "Third."], do: answers(ctx, text)
    drain()

    assert %{state: :answered, answer: "Second."} = now(second)
    assert %{state: :answered, answer: "First."} = now(first)
    assert %{state: :answered, answer: "Third."} = now(third)

    assert %{state: :succeeded, turn_since: nil, deadline_at: deadline} = run(first)
    assert DateTime.after?(deadline, waiting.deadline_at)

    assert [_redirect] = Ash.read!(Redirect, tenant: ctx.site.id, authorize?: false)
    assert_received {[:mishka_cms, :automation_run, :released], _ref, _ms, %{held_for: :turn}}
  end

  test "an answered run that waits its turn can be stopped, and leaves its place to the next",
       ctx do
    first = waits_for_card!(ctx)
    second = busy!(ctx)
    approve!(ctx, first)

    MishkaAutomation.cancel_run!(run(first), opts(ctx))
    assert %{state: :cancelled} = run(first)

    answers(ctx, "Second.")
    drain()
    assert %{state: :answered, answer: "Second."} = now(second)
    assert %{state: :cancelled} = run(first)

    assert 0 =
             Run
             |> Ash.Query.filter(waits_turn)
             |> Ash.count!(tenant: ctx.site.id, authorize?: false)
  end
end
