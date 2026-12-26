# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.ChatStartsTest do
  @moduledoc """
  A chat of the site as a start and as a place to write to (#48): a workflow waits for a message
  (`MishkaAutomation.TriggerType.Chat`), its step answers in the same room, and what it changes asks a
  person first.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Alert, Run, Signal, Wait}
  alias MishkaAutomation.Channels.Rooms
  alias MishkaAutomation.StepType.SendMessage
  alias MishkaAutomation.Triggers.{Answering, TriggerForm}
  alias MishkaAutomation.Trust.Gate

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    chat = ctx |> connect_chat!() |> step(:rule, ctx.admin, %{work: "everyone"})
    [room] = rooms(chat)
    %{chat: chat, room: room, before: length(lines(chat))}
  end

  defp waits!(ctx, settings, steps \\ []) do
    draft = %{
      "meta" => %{"name" => "Orders"},
      "triggers" => [%{"type" => "chat", "settings" => settings}],
      "groups" => [%{"key" => "one", "name" => "One"}],
      "steps" => if(steps == [], do: [wait_step()], else: steps)
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  defp wait_step,
    do: %{
      "id" => "one",
      "group" => "one",
      "type" => "delay",
      "name" => "Wait",
      "settings" => %{"seconds" => 5}
    }

  defp answer_step(channel),
    do: %{
      "id" => "one",
      "group" => "one",
      "type" => "cms.send_message",
      "name" => "Answer",
      "settings" => %{"channel" => channel, "text" => "We look at {{input.rest}}"}
    }

  # A step with these facts, and whether a run a chat started asks a person before it.
  defp facts do
    base = %{type: "t", kind: :tool, effect: :none, publishes: false, risk_class: nil}

    [
      {base, false},
      {%{base | kind: nil}, false},
      {%{base | effect: :undoable}, true},
      {%{base | effect: :outside}, true},
      {%{base | effect: :permanent}, true},
      {%{base | publishes: true}, true},
      {%{base | risk_class: "refund"}, true}
    ]
  end

  defp runs(ctx),
    do:
      Run
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false, page: false)

  defp approve(ctx) do
    [card] = Ash.read!(Wait, tenant: ctx.site.id, authorize?: false, page: false)
    {:ok, _answered} = MishkaAutomation.answer_wait(card, %{"answer" => "approved"}, opts(ctx))
    drain()
    card
  end

  defp said(ctx), do: ctx.chat |> lines() |> Enum.drop(ctx.before)
  defp here(ctx), do: %{"channel" => Rooms.key(ctx.room)}

  test "a message in its room starts the workflow with what was written", ctx do
    waits!(ctx, here(ctx))
    assert 200 = say(ctx.chat, "/order 12")
    drain()

    assert [run] = runs(ctx)
    assert run.started_by_kind == :chat
    assert run.started_by_label == "Lena Fischer in Lena Fischer"

    assert %{
             "text" => "/order 12",
             "command" => "order",
             "rest" => "12",
             "from" => "Lena Fischer"
           } =
             run.input

    assert run.input["room"] == Rooms.key(ctx.room)

    assert %{taken_by: "automation", note: "It started a workflow."} =
             ctx.chat |> events() |> List.last()
  end

  test "only what starts with its text starts it, in any case, once for one message", ctx do
    waits!(ctx, Map.put(here(ctx), "starts_with", "/Order"))
    say(ctx.chat, "hello there")
    say(ctx.chat, "/order 12")
    MishkaAutomation.Channels.Practice.World.again(ctx.chat.token)
    drain()
    assert [%{input: %{"rest" => "12"}}] = runs(ctx)
  end

  test "a workflow that waits in every room of the account hears each of them", ctx do
    waits!(ctx, %{"channel" => Rooms.account_key(ctx.chat.account.id)})
    say(ctx.chat, "hello")
    say(ctx.chat, "@Shop helper and here", in: group())
    drain()
    assert [_direct, _mention] = runs(ctx)
  end

  test "a message holds nobody up, so its workflow may wait and ask a person", ctx do
    assert waits!(ctx, here(ctx)).state == :active
    assert Answering.starts([%{"type" => "chat", "settings" => here(ctx)}]) == []

    chat = Enum.find(TriggerForm.kind_options(), &(&1[:value] == "chat"))
    refute "#{chat[:label]} #{chat[:description]}" =~ "at once"
  end

  test "a workflow switched off, of another room or of another site hears nothing", ctx do
    other = automation_site(%{})
    waits!(other, here(ctx))
    waits!(ctx, %{"channel" => Rooms.key(Ash.UUIDv7.generate())})
    off = waits!(ctx, here(ctx))
    MishkaAutomation.archive_workflow!(off, opts(ctx))

    say(ctx.chat, "hello")
    drain()
    assert runs(ctx) == [] and runs(other) == []
    assert %{taken_by: nil} = ctx.chat |> events() |> List.last()
  end

  test "nothing that was written is in a job", ctx do
    waits!(ctx, here(ctx))
    say(ctx.chat, "my secret order")
    drain()
    assert [_run] = runs(ctx)

    refute Oban.Job |> MishkaAutomation.Repo.all() |> inspect(limit: :infinity) =~ "secret order"
  end

  test "its answer waits for a person at level 1, and then goes to the room it came from", ctx do
    ctx |> waits!(here(ctx), [answer_step("room.here")]) |> at_level!(1)
    say(ctx.chat, "/order 12")
    drain()

    assert said(ctx) == [{"Lena Fischer", "/order 12"}]
    assert [%{state: :waiting}] = runs(ctx)
    assert %{decision: %{"look" => %{"label" => "What it sends"}}} = approve(ctx)

    assert [{_lena, _order}, {_bot, "We look at 12"}] = said(ctx)
    assert [%{state: :succeeded}] = runs(ctx)
  end

  test "a workflow a person starts writes to a room of its site, and to no other", ctx do
    steps = [answer_step(Rooms.key(ctx.room))]

    draft = %{
      "meta" => %{"name" => "Tell the chat"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "one", "name" => "One"}],
      "steps" => steps
    }

    assert SendMessage.repeat_on(%{"channel" => Rooms.key(ctx.room)}, ctx.site.id) == :keyed
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    start_run!(%{workflow_id: workflow.id, input: %{"rest" => "it"}}, opts(ctx))
    drain()
    approve(ctx)
    assert [{_bot, "We look at it"}] = said(ctx)

    other = automation_site(%{})
    theirs = published_workflow!(%{project_id: other.project.id, draft: draft}, opts(other))
    start_run!(%{workflow_id: theirs.id}, opts(other))
    drain()
    approve(other)
    assert [%{state: :failed}] = runs(other)
    assert length(said(ctx)) == 1
  end

  test "what a chat started is asked about at every level, and what only reads is not" do
    for level <- 1..4, {facts, asked?} <- facts() do
      assert Gate.at(level, :chat, facts) == if(asked?, do: 1, else: level)
      assert Gate.at(level, :person, facts) == level
    end
  end

  test "the places it may listen in are those of the site and of the person", ctx do
    account = Rooms.account_key(ctx.chat.account.id)
    room = Rooms.key(ctx.room)
    assert [{_all, ^account}, {name, ^room}] = Rooms.places(ctx.site.id, ctx.admin)
    assert name =~ "Lena Fischer"

    other = automation_site(%{})
    assert Rooms.places(ctx.site.id, other.admin) == []
    assert Rooms.places(other.site.id, other.admin) == []
    assert Rooms.name(other.site.id, room) == nil
    assert Rooms.fetch(other.site.id, room) == nil
    assert [{_gone, ^room}] = Rooms.with_kept([], room)
  end

  test "a signal of a chat keeps who wrote as its source, not the words", ctx do
    waits!(ctx, here(ctx))
    say(ctx.chat, "hello")
    drain()

    assert [%{source: "chat"}] =
             Ash.read!(Signal, tenant: ctx.site.id, authorize?: false, page: false)
  end

  test "an alert goes to a room of its site's chat, and is refused a room of another", ctx do
    key = Rooms.key(ctx.room)
    state = %{current_user: ctx.admin, defaults: %{site_id: ctx.site.id}}
    assert {_name, ^key} = state |> Alert.deliver_options() |> List.last()

    alert = alert!(ctx, ["bell", key])
    run = waits!(ctx, here(ctx)) |> then(&start_run!(%{workflow_id: &1.id}, opts(ctx)))

    for _line <- 1..3 do
      Ash.Seed.seed!(MishkaAutomation.RunEvent, %{
        site_id: ctx.site.id,
        run_id: run.id,
        kind: "step_failed",
        message: "The shop answered 401"
      })
    end

    AshOban.Test.schedule_and_run_triggers({Alert, :check}, with_recursion: true)
    drain()

    assert [{_bot, text}] = said(ctx)
    assert text =~ "Alert: Step errors"
    assert MishkaAutomationWeb.Control.Alerts.ways(alert) =~ "Lena Fischer"

    other = automation_site(%{})
    assert_raise Ash.Error.Invalid, ~r/Nothing delivers/, fn -> alert!(other, [key]) end
  end

  defp alert!(ctx, deliver) do
    MishkaAutomation.create_alert!(
      %{
        name: "Step errors",
        source: "step",
        level: "error",
        more_than: 2,
        within: 5,
        people: [ctx.admin.id],
        quiet: false,
        deliver: deliver
      },
      opts(ctx)
    )
  end
end
