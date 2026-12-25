# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.SharePostServerStopTest do
  @moduledoc """
  What #8 is done with: a post is published, a person approves its message, and the template "Share a
  published post" (`MishkaAutomation.Template.SharePost`) sends it to the site's own channel, while
  the server is killed on the way (`MishkaAutomation.Test.RealQueues.kill_server!/0`). The post
  starts one run, the card is asked once, and the channel's service gets the message once, wherever
  the server stops: before the send, in the middle of it, or after its answer and before the engine
  wrote it down.
  """
  # The queues, the blog's stand-in and the net's stub are the node's.
  use MishkaAutomation.Test.RealQueues, async: false

  import MishkaAutomation.Test.Ready, only: [connection!: 2, made!: 4]
  import MishkaAutomation.Test.UrlToDraft, only: [card!: 2]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{Channel, Topics}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.BlogDesk
  alias MishkaAutomation.Triggers.Taps
  alias MishkaInstaller.Event.Hook

  @moduletag :capture_log
  @published "blog:post:published"
  @piece [:mishka_cms, :automation_piece]

  setup :set_req_test_to_shared

  setup ctx do
    BlogDesk.install!()
    ctx = Map.put(ctx, :admin, ctx.opts[:actor])
    site_id = ctx.site.id
    connection!(ctx, "The team chat")

    on_exit(fn ->
      Taps.put(site_id, %{})
      :sys.get_state(Taps)
    end)

    ctx
  end

  # Holds the send at `point` until its server is killed, once; the service is asked with its key.
  defp stops!(point) do
    test = self()
    once = :atomics.new(1, [])

    held = fn at ->
      if at == point and :atomics.add_get(once, 1, 1) == 1 do
        send(test, :held)
        Process.sleep(:infinity)
      end
    end

    stub_net(fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      key = Plug.Conn.get_req_header(conn, "x-message-key")
      send(test, {:asked, key, JSON.decode!(body)})
      held.(:during)
      Req.Test.json(conn, %{"id" => "m-1"})
    end)

    name = "share-post-stop-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      name,
      [@piece ++ [:start], @piece ++ [:stop]],
      fn
        _start, %{system_time: _at}, %{step_id: "send"}, _config -> held.(:before)
        _stop, _took, %{step_id: "send"}, _config -> held.(:answered)
        _event, _took, _another_step, _config -> :ok
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(name) end)
  end

  # Publishes a post and approves its card: the run the post started, on its way to the send.
  defp approved!(ctx, key_header) do
    channel =
      [name: "News", connection: "The team chat", key_header: key_header]
      |> Kernel.++(ctx.opts)
      |> Generator.channel()
      |> Generator.generate()

    answers = %{"channel" => Channel.key(channel), "posts_at" => "https://example.com/blog"}
    workflow = made!(ctx, "share_post", answers, 4)
    :sys.get_state(Taps)

    for topic <- Topics.runs(ctx.site.id),
        do: Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

    post = BlogDesk.post!(ctx.site.id, %{title: "Blue mugs"})
    told = %{post: post, site_id: ctx.site.id, actor: ctx.admin}
    for _twice <- 1..2, do: Hook.call(@published, told)

    assert_hears(%Phoenix.Socket.Broadcast{payload: %{data: %{state: :waiting}}})
    assert [run] = MishkaAutomation.list_runs!(ctx.opts)
    assert run.workflow_id == workflow.id
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Topics.run_events(run.id))
    ctx |> card!(run) |> MishkaAutomation.answer_wait!(%{"answer" => "approved"}, ctx.opts)
    run
  end

  defp restarted!(ctx, run) do
    assert_hears(:held)
    kill_server!()
    start_server!()

    assert_hears(
      %Phoenix.Socket.Broadcast{payload: %{data: %{kind: kind}}}
      when kind in ["run_finished", "run_failed"]
    )

    :ok = stop_supervised(Oban)
    assert [%{id: id, state: state}] = MishkaAutomation.list_runs!(ctx.opts)
    assert id == run.id
    kinds = id |> MishkaAutomation.run_journal!(ctx.opts) |> Enum.map(& &1.kind)
    assert Enum.count(kinds, &(&1 == "wait_opened")) == 1
    state
  end

  defp asked(before \\ []) do
    receive do
      {:asked, key, body} -> asked([{key, body} | before])
    after
      0 -> before
    end
  end

  @message %{"text" => "Blue mugs\n\nhttps://example.com/blog/blue-mugs"}

  for point <- [:before, :answered] do
    test "the server killed #{point} the send: the message is sent once and the run goes on",
         ctx do
      stops!(unquote(point))
      run = approved!(ctx, nil)
      assert restarted!(ctx, run) == :succeeded
      assert [{[], @message}] = asked()
    end
  end

  test "killed in the middle of the send, a channel that knows no key is not asked again", ctx do
    stops!(:during)
    run = approved!(ctx, nil)
    assert restarted!(ctx, run) == :failed
    assert [{[], @message}] = asked()
  end

  test "killed in the middle of the send, a channel that knows a key is asked again with the same",
       ctx do
    stops!(:during)
    run = approved!(ctx, "x-message-key")
    assert restarted!(ctx, run) == :succeeded
    assert [{[<<_, _::binary>> = key], @message}, {[key], @message}] = asked()
  end
end
