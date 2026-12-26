# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.SocketsTest do
  @moduledoc """
  Which account has a kept connection, on which node, and what its row says (#51). A tree of the test's own
  (`MishkaAutomation.Channels.Sockets`) plays a node, and is told whether it leads as Oban's election tells
  it. The practice chat plays Discord.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Chat
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{ChannelAccount, ChannelEvent, ChannelSocket}
  alias MishkaAutomation.Channels.Discord.Gateway
  alias MishkaAutomation.Channels.Practice.Discord.Gateway, as: Discord
  alias MishkaAutomation.Channels.Sockets
  alias MishkaAutomation.Channels.Sockets.Keeper
  alias MishkaAutomation.Settings.Installed

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    ref = :telemetry_test.attach_event_handlers(self(), [Gateway.event(), Keeper.event()])
    on_exit(fn -> :telemetry.detach(ref) end)
    chat = connect_chat!(ctx, plays: "discord", name: "Desk")
    :ok = Discord.watch(chat.token)
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "automation:#{ctx.site.id}:bots")
    %{chat: chat, ref: ref}
  end

  # A node of its own, which leads from now on.
  defp node!(name \\ __MODULE__.One, leads? \\ true) do
    start_supervised!({Sockets, name: name, oban: name}, id: name)
    if leads?, do: leads(name, true)
    name
  end

  defp leads(name, leads?) do
    :telemetry.execute([:oban, :peer, :election, :stop], %{duration: 1}, %{
      conf: %{name: name},
      leader: leads?,
      was_leader: not leads?
    })
  end

  # What the node did when it compared once more. The comparisons before it are passed over.
  defp pass(name) do
    event = Keeper.event()
    send(Sockets.keeper(name), :pass)
    assert_receive {^event, _ref, counts, %{keeper: ^name}}
    counts
  end

  # Forgets the comparisons that were told until now, with none still on its way.
  defp flush(name) do
    :sys.get_state(Sockets.keeper(name))
    event = Keeper.event()

    receive do
      {^event, _ref, _counts, _about} -> flush(name)
    after
      0 -> :ok
    end
  end

  defp listen(ctx, way \\ "mentions"), do: step(ctx.chat, :listen, ctx.admin, %{way: way})

  defp change(%{chat: %{account: %{id: id}}}, state) do
    event = Gateway.event()
    assert_receive {^event, _ref, _wait, %{account_id: ^id, state: ^state} = said}
    said
  end

  # The row, once it was told that it says `state`.
  defp row(ctx, state) do
    assert_receive %Phoenix.Socket.Broadcast{event: "socket", payload: %{data: %{state: ^state}}}
    socket(ctx)
  end

  defp socket(%{chat: %{account: account}}) do
    ChannelSocket
    |> Ash.Query.filter_input(%{account_id: %{eq: account.id}})
    |> Ash.read_one!(tenant: account.site_id, authorize?: false)
  end

  test "an account has one from the moment it listens for mentions, and none before", ctx do
    name = node!()
    refute Sockets.whereis(ctx.chat.account.id, name)
    listen(ctx)
    change(ctx, :ready)
    assert Sockets.whereis(ctx.chat.account.id, name)
    assert %{state: :ready, why: nil, next_at: nil, since: %DateTime{}} = row(ctx, :ready)
    assert say(ctx.chat, "Hi") == :told
    # The commands go on over HTTP.
    assert say(ctx.chat, "/ask When?", in: group()) == 200
  end

  test "back to commands alone it is closed for good, and its row is gone", ctx do
    name = node!()
    listen(ctx)
    change(ctx, :ready)
    row(ctx, :ready)
    down = Process.monitor(Sockets.whereis(ctx.chat.account.id, name))
    listen(ctx, "commands")
    assert_receive {:discord, {:hung_up, 1_000}}
    assert_receive {:DOWN, ^down, :process, _pid, _why}
    assert_receive %Phoenix.Socket.Broadcast{event: "socket_gone"}
    refute socket(ctx)
    assert say(ctx.chat, "Hi") == :kept
    assert say(ctx.chat, "/ask When?", in: group()) == 200
  end

  test "a paused account goes on hearing, and an ended one does not", ctx do
    node!()
    listen(ctx)
    change(ctx, :ready)
    row(ctx, :ready)
    chat = step(ctx.chat, :pause, ctx.admin)
    assert say(chat, "Hi") == :told
    chat = step(chat, :resume, ctx.admin)
    assert %{state: :ready} = socket(ctx)
    refute_received {:discord, {:hung_up, _code}}
    step(chat, :disconnect, ctx.admin, %{why: "Not needed"})
    assert_receive {:discord, {:hung_up, 1_000}}
  end

  test "a site that switched Discord off has none, and one again once it is on", ctx do
    name = node!()
    listen(ctx)
    change(ctx, :ready)
    row(ctx, :ready)
    down = Process.monitor(Sockets.whereis(ctx.chat.account.id, name))
    switch(ctx, false)
    send(Sockets.keeper(name), :pass)
    assert_receive {:discord, {:hung_up, 1_000}}
    assert_receive {:DOWN, ^down, :process, _pid, _why}
    switch(ctx, true)
    send(Sockets.keeper(name), :pass)
    change(ctx, :ready)
  end

  test "a token Discord does not know makes the account fail, and nothing tries it again", ctx do
    name = node!()
    Discord.play(ctx.chat.token, refuses: 4_004)
    listen(ctx)
    assert %{why: :token} = change(ctx, :stopped)
    assert %{state: :stopped, why: "token"} = row(ctx, :stopped)

    assert_receive %Phoenix.Socket.Broadcast{
      event: "account",
      payload: %{data: %{state: :failing}}
    }

    assert %{account: %{state: :failing, failure: failure}} = read(ctx.chat)
    assert failure =~ "does not know the token"

    # One that began before the stop may still be told: what follows it did not.
    flush(name)
    pass(name)
    assert %{wanted: 0, started: 0} = pass(name)
    refute Sockets.whereis(ctx.chat.account.id, name)

    # A person who mended it turns it on again.
    Discord.play(ctx.chat.token, refuses: nil)
    ctx.chat |> read() |> step(:resume, ctx.admin)
    change(ctx, :ready)
  end

  test "one that can only be mended at Discord stays stopped with its number", ctx do
    node!()
    Discord.play(ctx.chat.token, refuses: 4_014)
    listen(ctx)
    assert %{state: :stopped, why: "intents", code: 4_014} = row(ctx, :stopped)
    assert %{account: %{state: :connected}} = read(ctx.chat)
    assert say(ctx.chat, "/ask When?", in: group()) == 200
  end

  test "an older word of the same connection does not take the place of a newer one", ctx do
    account = ctx.chat.account
    now = DateTime.utc_now()
    link = Ash.UUIDv7.generate()

    tell = fn state, at, link_id ->
      ChannelSocket
      |> Ash.Changeset.for_create(
        :tell,
        %{account_id: account.id, state: state, since: at, link_id: link_id},
        tenant: account.site_id,
        context: %{private: %{ash_oban?: true}}
      )
      |> Ash.create!()
    end

    tell.(:ready, now, link)
    tell.(:connecting, DateTime.add(now, -1), link)
    assert %{state: :ready} = socket(ctx)
    # A node whose clock is behind took over.
    tell.(:connecting, DateTime.add(now, -5), Ash.UUIDv7.generate())
    assert %{state: :connecting} = socket(ctx)
  end

  test "only the site reads how its connections stand, and nobody writes it", ctx do
    account = ctx.chat.account

    told = %{
      account_id: account.id,
      state: :ready,
      since: DateTime.utc_now(),
      link_id: account.id
    }

    assert {:error, %Ash.Error.Forbidden{}} =
             ChannelSocket
             |> Ash.Changeset.for_create(:tell, told, tenant: account.site_id, actor: ctx.admin)
             |> Ash.create()

    assert {:ok, []} = Ash.read(ChannelSocket, tenant: account.site_id, actor: ctx.admin)
  end

  describe "from node to node" do
    # The texts the account heard, once each.
    defp heard(%{chat: %{account: account}}) do
      ChannelEvent
      |> Ash.Query.filter_input(%{account_id: %{eq: account.id}, kind: %{eq: :direct}})
      |> Ash.read!(tenant: account.site_id, authorize?: false)
      |> Enum.map(& &1.text)
      |> Enum.sort()
    end

    defp gone(ctx, name) do
      pid = Sockets.whereis(ctx.chat.account.id, name)
      down = Process.monitor(pid)
      fn -> assert_receive {:DOWN, ^down, :process, ^pid, _why} end
    end

    test "the next leader goes on where the last one stopped, and nothing is lost", ctx do
      one = node!(__MODULE__.One)
      two = node!(__MODULE__.Two, false)
      listen(ctx)
      change(ctx, :ready)
      assert say(ctx.chat, "Before") == :told
      ended = gone(ctx, one)
      leads(one, false)
      ended.()
      assert say(ctx.chat, "Between") == :told

      leads(two, true)
      assert_receive {:discord, {:resumed, 2}}
      change(ctx, :ready)
      assert say(ctx.chat, "After") == :told
      :ok = Sockets.leave(two)
      assert heard(ctx) == ["After", "Before", "Between"]
      # The first and only sign-in was the first node's.
      assert_received {:discord, {:signed_in, _intents}}
      refute_received {:discord, {:signed_in, _intents}}
    end

    test "while two lead for a moment, a message is kept once", ctx do
      one = node!(__MODULE__.One)
      two = node!(__MODULE__.Two)
      listen(ctx)
      change(ctx, :ready)
      change(ctx, :ready)
      assert say(ctx.chat, "Hi") == :told
      :ok = Sockets.leave(one)
      :ok = Sockets.leave(two)
      assert heard(ctx) == ["Hi"]
    end

    test "one that was killed goes on from the place that was kept", ctx do
      name = node!()
      listen(ctx)
      change(ctx, :ready)
      ended = gone(ctx, name)
      ctx.chat.account.id |> Sockets.whereis(name) |> Process.exit(:kill)
      ended.()
      send(Sockets.keeper(name), :pass)
      change(ctx, :ready)
      assert say(ctx.chat, "Hi") == :told
      :ok = Sockets.leave(name)
      assert heard(ctx) == ["Hi"]
    end

    test "one that is gone counts as gone, also while its name still stands", ctx do
      name = node!()
      listen(ctx)
      change(ctx, :ready)
      # What takes the names of the dead away is held up.
      names =
        for {_id, pid, _type, _of} <- Supervisor.which_children(Sockets.names(name)), do: pid

      Enum.each(names, &:sys.suspend/1)
      ended = gone(ctx, name)
      ctx.chat.account.id |> Sockets.whereis(name) |> Process.exit(:kill)
      ended.()
      refute Sockets.whereis(ctx.chat.account.id, name)
      flush(name)
      assert %{started: 1} = pass(name)
      change(ctx, :ready)
      Enum.each(names, &:sys.resume/1)
    end

    test "a server that stops starts none any more, whatever the election says", ctx do
      name = node!()
      listen(ctx)
      change(ctx, :ready)
      :ok = Sockets.leave(name)
      refute Sockets.whereis(ctx.chat.account.id, name)
      leads(name, true)
      :sys.get_state(Sockets.keeper(name))
      refute Keeper.leads?(name)
      # Sealed, so neither the session nor the bot's own id can be read in the row.
      assert %{state: :ready, sealed_session: sealed} = socket(ctx)
      refute sealed =~ "seq"
    end
  end

  test "a start that is still under way when its node leads no more leaves nothing", ctx do
    name = node!(__MODULE__.One, false)
    listen(ctx)
    account = ctx.chat.account
    assert :ok = Sockets.start(account.site_id, account.id, name)
    refute Sockets.whereis(account.id, name)
    :ok = Sockets.leave(name)
    # Nothing was told either: it would stand over what the node that leads wrote.
    refute socket(ctx)
    refute_received {:discord, {:signed_in, _intents}}
  end

  test "an account of another site is untouched by all of it", ctx do
    name = node!()
    listen(ctx)
    change(ctx, :ready)

    others =
      ChannelAccount
      |> Ash.Query.for_read(:engine_read, %{}, context: %{private: %{ash_oban?: true}})
      |> Ash.read!()
      |> Enum.reject(&(&1.id == ctx.chat.account.id))

    for other <- others, do: refute(Sockets.whereis(other.id, name))
  end

  defp switch(ctx, on?),
    do: {:ok, _set} = Installed.set(ctx.admin, ctx.site.id, "mishka_automation_discord", on?)
end
