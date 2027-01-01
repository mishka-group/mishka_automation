# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.SignalsTest do
  @moduledoc """
  A named signal that wakes a bot (#59): what it brings stands in the mailbox as data, the same event is one wake, a
  flood is not many, and its caps, its pause, its site and the depth of a chain hold as for any wake.
  """

  # The job queue, the site's switch and the stand-in provider are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]
  import MishkaAutomation.Test.BotDesk

  alias MishkaAutomation.{BotItem, Provision, Scope, Signal}
  alias MishkaAutomation.Bots.Signals
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Resources.Actions.SignalTriggers
  alias MishkaAutomation.StepType.Signal, as: Step
  alias MishkaAutomation.Test.OutsideServer
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Triggers.Bridges

  require Ash.Query

  setup [:site, :desk]

  defp items(site_id) do
    BotItem
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
  end

  defp log(ctx),
    do: Signal |> Ash.Query.sort(id: :asc) |> Ash.read!(tenant: ctx.site.id, authorize?: false)

  # The marks of words from outside its run began with.
  defp woke_with(ctx, item) do
    run = Ash.get!(MishkaAutomation.Run, item.run_id, opts(ctx))
    get_in(run.data, ["touched", "input"]) || []
  end

  defp paid(ctx, payload \\ %{"id" => 7}, opts \\ []),
    do: SignalTriggers.signal(ctx.site.id, "order.paid", payload, opts)

  test "wakes the bots that name it with what it brought, and no other", ctx do
    bot = bot!(ctx, %{signals: ["order.paid"], job: "Thanks who paid."})
    bot!(ctx, %{name: "Deaf", signals: ["order.sent"]})

    old = bot!(ctx, %{name: "Old", signals: ["order.paid"]})
    MishkaAutomation.archive_bot!(old, %{archive_note: "Done."}, opts(ctx))

    other = site(%{})
    Provision.install(other.site.id, other.admin)
    bot!(other, %{signals: ["order.paid"], tools: []})

    searches(ctx)
    answers(ctx, "Thanked.")
    assert paid(ctx, %{"id" => 7, "api_key" => "very-secret"}) == 1
    drain()

    assert [%{state: :answered, touched: [%{"door" => "signal"}], chain: 0} = item] =
             items(ctx.site.id)

    assert item.bot_id == bot.id
    assert item.text =~ "Thanks who paid."
    assert item.text =~ ~s(The signal "order.paid" came.)
    assert item.text =~ ~s("id":7)
    refute item.text =~ "very-secret"
    assert items(other.site.id) == []

    assert_received {:ai_stand_in, _port, %{body: body}}

    [%{"content" => asked} | _rest] = body["messages"]
    assert unmarked(asked) =~ "The signal order.paid writes to you"

    assert [%{outcome: :woke, trigger_title: "order.paid", note: note}] = log(ctx)
    assert note =~ "Desk bot"
    assert [%{"door" => "signal"}] = woke_with(ctx, item)

    # A stranger may have written it, so the bot finds what a visitor finds, and no note of the site.
    refute told() =~ "fourteen days"
  end

  test "whose words are the site's own asks for no more care, unless a mark came with them",
       ctx do
    bot!(ctx, %{signals: ["order.paid"]})
    for _wake <- 1..2, do: answers(ctx, "Thanked.")

    assert paid(ctx, %{"id" => 7}, words: :ours) == 1
    drain()
    assert [%{touched: []} = ours] = items(ctx.site.id)
    assert woke_with(ctx, ours) == []

    bots = Signals.listening(ctx.site.id, "order.paid")
    came = %{name: "order.paid", payload: %{"id" => 8}}
    marks = [Words.mark("webhook", "mona", "read"), Words.mark("webhook", nil, nil, "Shop")]
    assert Signals.wake(ctx.site.id, bots, Map.put(came, :touched, marks)) == 1
    drain()

    assert [_ours, %{touched: [stranger, trusted]}] = items(ctx.site.id)
    assert stranger == Words.mark("signal")
    assert trusted == Words.mark("signal", nil, nil, "Shop")
  end

  test "what an outside server may have told the bot meanwhile stays with the item", ctx do
    outside = OutsideServer.start!(tools: [OutsideServer.tool("list", read: true)])

    MishkaAutomation.HubServer
    |> Ash.Changeset.for_create(
      :add,
      %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"},
      opts(ctx)
    )
    |> Ash.create!()

    drain()
    tool = Tools.of("outside:issues:list", ctx.site.id)
    bot!(ctx, %{signals: ["order.paid"], tools: ["knowledge.search", tool.name]})

    answers(ctx, "Thanked.")
    assert paid(ctx, %{"id" => 7}, words: :ours) == 1
    drain()
    assert [%{state: :answered, touched: [], read_outside: true}] = items(ctx.site.id)
  end

  test "the same event is one wake, also after it was read, and another one is another", ctx do
    bot!(ctx, %{signals: ["order.paid"]})
    answers(ctx, "Thanked.")
    assert paid(ctx, %{"id" => 7}, event_id: "order-7") == 1
    drain()
    assert paid(ctx, %{"id" => 7}, event_id: "order-7") == 0
    assert [%{state: :answered}] = items(ctx.site.id)
    assert paid(ctx, %{"id" => 7}, event_id: "order-8") == 1
    assert length(items(ctx.site.id)) == 2
    assert length(log(ctx)) == 2
  end

  test "of a paused bot waits in its mailbox, and more than twenty are one with the newest",
       ctx do
    bot = bot!(ctx, %{signals: ["order.paid"]})
    MishkaAutomation.pause_bot!(bot, %{pause_note: "Tidying."}, opts(ctx))

    assert paid(ctx) == 1
    assert paid(ctx) == 1
    assert [%{times: 2, state: :waiting}] = items(ctx.site.id)

    for id <- 8..30, do: paid(ctx, %{"id" => id})
    drain()

    items = items(ctx.site.id)
    assert length(items) == 21
    assert Enum.all?(items, &(&1.state == :waiting))
    merged = List.last(items)
    assert merged.times == 4
    assert merged.text =~ ~s("id":30)
  end

  test "deeper in a chain than the site allows wakes nobody", ctx do
    bot!(ctx, %{signals: ["order.paid"]})
    assert paid(ctx, %{}, depth: 99) == 0
    assert items(ctx.site.id) == []
    assert log(ctx) == []
  end

  test "sent by a step of a workflow is delivered once, one deeper, with no stranger's words",
       ctx do
    bot!(ctx, %{signals: ["order.paid"]})
    project = create_project!(opts(ctx) ++ [name: "Shop"])

    draft = %{
      "meta" => %{"name" => "Paid"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "send",
          "group" => "g",
          "type" => "signal",
          "name" => "Send",
          "settings" => %{"name" => "order.paid", "data" => %{"id" => "{{input.id}}"}}
        }
      ]
    }

    workflow =
      published_workflow!([name: "Paid", project_id: project.id, draft: draft], opts(ctx))

    answers(ctx, "Thanked.")
    run = start_run!(%{workflow_id: workflow.id, input: %{"id" => 7}}, opts(ctx))
    drain()

    [step] =
      MishkaAutomation.StepRun
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.read!(opts(ctx))

    assert %{"bots" => 1, "count" => 0} = step.output
    assert [%{state: :answered, chain: 1, touched: [], text: text}] = items(ctx.site.id)
    assert text =~ ~s("id":7)

    [effect] = Ash.read!(MishkaAutomation.Effect, tenant: ctx.site.id, authorize?: false)
    assert :ok = Step.deliver(effect.payload, %{site_id: ctx.site.id, key: effect.key})
    assert [_one] = items(ctx.site.id)
  end

  test "is named in small letters with dots, and a form offers the names the site knows", ctx do
    assert {:error, %{errors: [%{field: :signals} | _more]}} =
             Scope.create(
               MishkaAutomation.Bot,
               :create,
               %{name: "Loud", job: "Waits.", signals: ["Order paid!"]},
               ctx.admin,
               ctx.site.id
             )

    bot!(ctx, %{signals: ["order.paid"]})
    {:ok, _bridge} = Bridges.attach(name: "till.closed", telemetry: [:shop, :till, :closed])
    on_exit(fn -> Bridges.detach("till.closed") end)
    known = Signals.known(ctx.site.id)
    assert "order.paid" in known
    assert "till.closed" in known
  end
end
