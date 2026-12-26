# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.DiscordGatewayTest do
  @moduledoc """
  The kept connection to Discord (#51) against a stand-in that plays Discord's side
  (`MishkaAutomation.Channels.Practice.Discord.Gateway`): each way it can break off, and what it does then. A test waits
  for what the stand-in saw or for the connection's telemetry, never for time.
  """

  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias MishkaAutomation.Channels.Discord.Gateway
  alias MishkaAutomation.Channels.Practice
  alias MishkaAutomation.Channels.Practice.Discord.Gateway, as: Discord
  alias MishkaAutomation.Channels.Practice.World

  setup do
    token = Practice.Discord.make_app("Shop helper", nil)
    {:ok, %{id: number}} = World.bot(token)
    :ok = Discord.watch(token)
    ref = :telemetry_test.attach_event_handlers(self(), [Gateway.event()])
    on_exit(fn -> :telemetry.detach(ref) end)
    %{token: token, me: Discord.me(number), account: Ash.UUIDv7.generate(), ref: ref}
  end

  defp connect(ctx, opts \\ []) do
    test = self()
    tasks = ctx[:tasks] || start_supervised!(Task.Supervisor, id: make_ref())

    start_supervised!(
      {Gateway,
       Keyword.merge(
         [
           site_id: "one",
           account_id: ctx.account,
           secrets: fn -> %{token: ctx.token} end,
           tasks: tasks,
           hear: &send(test, {:heard, JSON.decode!(&1)["message"]["id"]}),
           wire: Discord,
           pauses: %{first: 2, most: 4, again: 1}
         ],
         opts
       )}
    )
  end

  defp ready(ctx, opts \\ []) do
    pid = connect(ctx, opts)
    assert_receive {:discord, {:signed_in, _intents}}
    assert %{state: :ready} = change(ctx, :ready)
    pid
  end

  # The next time the connection of this test says `state`.
  defp change(%{ref: ref, account: account}, state) do
    event = Gateway.event()

    assert_receive {^event, ^ref, measured, %{account_id: ^account, state: ^state} = said}
    Map.merge(said, measured)
  end

  defp message(id, more \\ %{}),
    do: Map.merge(%{"id" => id, "content" => "Hi", "author" => %{"id" => "41"}}, more)

  defp mention(id, me), do: message(id, %{"guild_id" => "77", "mentions" => [%{"id" => me}]})

  describe "a connection" do
    test "signs in with the two intents, and hands on what is for the bot alone", ctx do
      connect(ctx)
      assert %{why: nil} = change(ctx, :connecting)
      assert_receive {:discord, {:signed_in, 4_608}}
      assert %{platform: "discord", site_id: "one"} = change(ctx, :ready)

      for message <- [
            message("a channel's", %{"guild_id" => "77", "mentions" => []}),
            message("somebody else's", %{"guild_id" => "77", "mentions" => [%{"id" => "42"}]}),
            "a bot's" |> mention(ctx.me) |> put_in(["author", "bot"], true),
            "a webhook's" |> mention(ctx.me) |> Map.put("webhook_id", "9"),
            message("its own", %{"author" => %{"id" => ctx.me}}),
            mention("a mention", ctx.me),
            message("a direct one")
          ],
          do: assert(Discord.tell(ctx.token, "MESSAGE_CREATE", message) == 1)

      assert_receive {:heard, "a mention"}
      assert_receive {:heard, "a direct one"}
      refute_received {:heard, _another}
    end

    test "answers with a heartbeat that names the last event, and at once when it is asked",
         ctx do
      ready(ctx)
      Discord.tell(ctx.token, "TYPING_START", %{})
      Discord.act(ctx.token, :beat)
      assert_receive {:discord, {:heartbeat, 2}}
      assert Discord.open_count(ctx.token) == 1
    end

    test "beats by itself as often as Discord says", ctx do
      Discord.play(ctx.token, interval: 3)
      ready(ctx)
      for _beat <- 1..4, do: assert_receive({:discord, {:heartbeat, 1}})
      assert Discord.open_count(ctx.token) == 1
    end
  end

  describe "a connection that breaks off" do
    test "is resumed where it stopped, and hears what it missed once", ctx do
      ready(ctx)
      Discord.tell(ctx.token, "MESSAGE_CREATE", message("before"))
      assert_receive {:heard, "before"}

      Discord.act(ctx.token, :drop)
      assert Discord.tell(ctx.token, "MESSAGE_CREATE", message("meanwhile")) == 1
      assert %{why: :dropped, wait_ms: wait} = change(ctx, :reconnecting)
      assert wait in 1..2

      assert_receive {:discord, {:resumed, 2}}
      assert_receive {:heard, "meanwhile"}
      change(ctx, :ready)
      refute_received {:heard, "before"}
      refute_received {:discord, {:signed_in, _intents}}
    end

    test "is one that answers no heartbeat, though nothing says so", ctx do
      Discord.play(ctx.token, interval: 3, answers?: false)
      connect(ctx)
      assert_receive {:discord, {:heartbeat, _seq}}
      assert_receive {:discord, {:hung_up, 4_000}}
      assert_receive {:discord, {:resumed, _seq}}
    end

    test "is resumed when Discord asks for another one, and when it says the session goes on",
         ctx do
      ready(ctx)

      for wish <- [:reconnect, {:invalid, true}] do
        Discord.act(ctx.token, wish)
        assert_receive {:discord, {:hung_up, 4_000}}
        assert_receive {:discord, {:resumed, _seq}}
        change(ctx, :ready)
      end

      refute_received {:discord, {:signed_in, _intents}}
    end

    test "asks where to go when the address of its session leads nowhere, and still goes on",
         ctx do
      ready(ctx)
      Discord.play(ctx.token, shut?: true, left: 0)
      Discord.act(ctx.token, :drop)
      assert %{why: :dropped} = change(ctx, :reconnecting)
      assert %{why: :unreachable} = change(ctx, :reconnecting)
      Discord.play(ctx.token, shut?: false)
      assert_receive {:discord, {:resumed, _seq}}
      change(ctx, :ready)
    end

    test "waits longer after each try, and little again after a connection that held", ctx do
      ready(ctx, pauses: %{first: 2, most: 8, steady: 0})
      Discord.play(ctx.token, shut?: true)
      Discord.act(ctx.token, :drop)
      waits = for _try <- 1..5, do: change(ctx, :reconnecting).wait_ms

      for {wait, longest} <- Enum.zip(waits, [2, 4, 8, 8, 8]),
          do: assert(wait in div(longest, 2)..longest)

      Discord.play(ctx.token, shut?: false)
      change(ctx, :ready)
      Discord.act(ctx.token, :reconnect)
      assert %{wait_ms: wait} = asked_again(ctx)
      assert wait in 1..2
    end

    test "signs in anew when Discord took the session back", ctx do
      ready(ctx)
      Discord.act(ctx.token, {:invalid, false})
      assert_receive {:discord, {:signed_in, _intents}}
      change(ctx, :ready)
      refute_received {:discord, {:resumed, _seq}}
    end

    test "comes back after each number that allows it", ctx do
      ready(ctx)

      for code <- [4_000, 4_001, 4_002, 4_003, 4_005, 4_008] do
        Discord.act(ctx.token, {:close, code})
        assert %{why: :closed, code: ^code} = change(ctx, :reconnecting)
        assert_receive {:discord, {:resumed, _seq}}
        change(ctx, :ready)
      end

      for code <- [4_007, 4_009] do
        Discord.act(ctx.token, {:close, code})
        assert_receive {:discord, {:signed_in, _intents}}
        change(ctx, :ready)
      end
    end
  end

  describe "a connection that ends" do
    test "does so with the reason after each number that allows no other try", ctx do
      for {code, why} <- [{4_004, :token}, {4_011, :servers}, {4_014, :intents}] do
        assert ended_with(ctx, code) == why
      end

      log =
        capture_log(fn ->
          for code <- [4_010, 4_012, 4_013], do: assert(ended_with(ctx, code) == :ours)
        end)

      assert log =~ "4012"
      refute log =~ ctx.token
    end

    test "is turned off by a person, and Discord forgets the session", ctx do
      pid = ready(ctx)
      down = Process.monitor(pid)
      send(pid, {:channel_socket, :turn_off})
      assert_receive {:discord, {:hung_up, 1_000}}
      assert %{why: :off} = change(ctx, :stopped)
      assert_receive {:DOWN, ^down, :process, ^pid, {:shutdown, {:stopped, :off}}}
      assert Discord.tell(ctx.token, "MESSAGE_CREATE", message("later")) == 0
    end

    test "is left to another node, and the session stays at Discord", ctx do
      send(ready(ctx), {:channel_socket, :leave})
      assert_receive {:discord, {:hung_up, 4_000}}
      assert %{why: :not_leading} = change(ctx, :stopped)
      assert Discord.tell(ctx.token, "MESSAGE_CREATE", message("later")) == 1
    end

    test "with its node keeps the session at Discord", ctx do
      ready(ctx)
      :ok = stop_supervised({Gateway, ctx.account})
      assert_receive {:discord, {:hung_up, 4_000}}
      assert Discord.tell(ctx.token, "MESSAGE_CREATE", message("later")) == 1
    end

    test "on a node that does not lead, before it opens or tells anything", ctx do
      assert connect(ctx, leads?: fn -> false end) == :undefined
      event = Gateway.event()
      refute_received {^event, _ref, _measured, _said}
      refute_received {:discord, _anything}
    end

    test "does not come back once its node leads no more", ctx do
      leads = :atomics.new(1, [])
      :atomics.put(leads, 1, 1)
      ready(ctx, leads?: fn -> :atomics.get(leads, 1) == 1 end)
      :atomics.put(leads, 1, 0)
      Discord.act(ctx.token, :drop)
      assert %{why: :not_leading} = change(ctx, :stopped)
      assert Discord.open_count(ctx.token) == 0
    end

    test "when Discord does not know the token, asked before any sign-in", ctx do
      World.answer_with(ctx.token, :denied)
      connect(ctx)
      assert %{why: :token} = change(ctx, :stopped)
      refute_received {:discord, _anything}
    end

    test "when the account has no token any more", ctx do
      connect(ctx, secrets: fn -> %{} end)
      assert %{why: :token} = change(ctx, :stopped)
    end

    test "of a practice chat that began anew, and the real Discord is not asked", ctx do
      gone = Practice.Discord.token("12345678")
      assert Practice.Discord.stand_in(gone) == Practice.Discord
      connect(ctx, secrets: fn -> %{token: gone} end)
      assert %{why: :token} = change(ctx, :stopped)
      refute Practice.Discord.stand_in("another." <> gone)
    end
  end

  describe "handing on" do
    # Each task tells the test which message it has, and holds it until it is let go or the test is over.
    defp held(ctx) do
      test = self()

      hear = fn body ->
        over = Process.monitor(test)
        send(test, {:has, self(), JSON.decode!(body)["message"]["id"]})

        receive do
          :go -> :ok
          {:DOWN, ^over, :process, _test, _why} -> :ok
        end
      end

      ready(ctx, [hear: hear] ++ Map.get(ctx, :more, []))
    end

    # Keeps a place by telling the test of it.
    defp keeps do
      test = self()

      fn place ->
        send(test, {:kept, place})
        :ok
      end
    end

    defp tell(ctx, ids),
      do: for(id <- ids, do: Discord.tell(ctx.token, "MESSAGE_CREATE", message(to_string(id))))

    defp has(ids) do
      for id <- ids do
        id = to_string(id)
        assert_receive {:has, pid, ^id}
        pid
      end
    end

    test "is 20 at a time, and the next one goes when one is done", ctx do
      held(ctx)
      tell(ctx, 1..21)
      [first | _more] = has(1..20)
      Discord.act(ctx.token, :beat)
      assert_receive {:discord, {:heartbeat, 22}}
      refute_received {:has, _pid, "21"}
      send(first, :go)
      has([21])
    end

    test "is not passed by the place it goes on from, until it is done", ctx do
      ctx = Map.put(ctx, :more, keep: keeps(), pauses: %{keep: 1})
      pid = held(ctx)
      assert_receive {:kept, %{seq: 1, id: id, me: me}}
      assert me == ctx.me
      tell(ctx, ["one", "two"])
      [one, two] = has(["one", "two"])
      # Past what is not for the bot, but not past the first that waits.
      Discord.tell(ctx.token, "TYPING_START", %{})
      send(two, :go)
      send(one, :go)
      assert_receive {:kept, %{seq: 4, id: ^id}}
      refute_received {:kept, %{seq: 2}}

      tell(ctx, ["three"])
      [three] = has(["three"])
      down = Process.monitor(pid)
      send(pid, {:channel_socket, :leave})
      assert_receive {:discord, {:hung_up, 4_000}}
      send(three, :go)
      assert_receive {:DOWN, ^down, :process, ^pid, _why}
      assert_received {:kept, %{seq: 5, id: ^id}}
    end

    test "goes on where another node stopped, with no new sign-in", ctx do
      pid = ready(ctx, keep: keeps())
      down = Process.monitor(pid)
      send(pid, {:channel_socket, :leave})
      assert_receive {:DOWN, ^down, :process, ^pid, _why}
      assert_received {:kept, place}
      Discord.tell(ctx.token, "MESSAGE_CREATE", message("meanwhile"))

      connect(ctx, session: place |> JSON.encode!() |> JSON.decode!())
      assert_receive {:discord, {:resumed, 1}}
      assert_receive {:heard, "meanwhile"}
      refute_received {:discord, {:signed_in, _intents}}
    end

    test "of a flood stops at 200 waiting, says how many it dropped, and keeps its heartbeat",
         ctx do
      ref = :telemetry_test.attach_event_handlers(self(), [Gateway.dropped_event()])
      on_exit(fn -> :telemetry.detach(ref) end)
      held(ctx)
      event = Gateway.dropped_event()
      account = ctx.account

      log =
        capture_log(fn ->
          tell(ctx, 1..5_000)

          for _dropped <- 1..4_780,
              do: assert_receive({^event, ^ref, %{count: 1}, %{account_id: ^account}})
        end)

      # Once, not for each.
      assert [_before, _after] = String.split(log, "hears more from Discord")

      refute_received {^event, ^ref, _count, _about}
      Discord.act(ctx.token, :beat)
      assert_receive {:discord, {:heartbeat, 5_001}}
    end

    test "goes on when a task breaks, and is waited for when the connection ends", ctx do
      pid = held(ctx)
      tell(ctx, 1..21)
      [broken | rest] = has(1..20)
      Process.exit(broken, :kill)
      last = has([21])
      down = Process.monitor(pid)
      send(pid, {:channel_socket, :turn_off})
      assert_receive {:discord, {:hung_up, 1_000}}
      refute_received {:DOWN, ^down, _process, _pid, _why}
      for task <- rest ++ last, do: send(task, :go)
      assert_receive {:DOWN, ^down, :process, ^pid, {:shutdown, {:stopped, :off}}}
    end
  end

  test "it rests while Discord allows few sign-ins, and goes on when they are full again", ctx do
    Discord.play(ctx.token, left: 99, again_ms: 3)
    connect(ctx)
    assert %{why: :few_left, wait_ms: 3} = change(ctx, :resting)
    refute_received {:discord, {:signed_in, _intents}}
    Discord.play(ctx.token, left: 1_000)
    assert_receive {:discord, {:signed_in, _intents}}
    change(ctx, :ready)
  end

  describe "the token" do
    test "is in no state of the process, whoever asks for it", ctx do
      pid = ready(ctx)
      status = inspect(:sys.get_status(pid), limit: :infinity, printable_limit: :infinity)
      assert status =~ ctx.account
      refute status =~ ctx.token

      refute inspect(:sys.get_state(pid), limit: :infinity, printable_limit: :infinity) =~
               ctx.token
    end

    defmodule Breaks do
      @moduledoc "A wire that breaks with the frame of the sign-in in its hand."
      @behaviour Gateway.Wire
      alias MishkaAutomation.Channels.Practice.Discord.Gateway, as: Discord

      @impl true
      defdelegate trusted?(url), to: Discord
      @impl true
      defdelegate open(url), to: Discord
      @impl true
      defdelegate heard(link, message), to: Discord
      @impl true
      defdelegate close(link, code), to: Discord
      @impl true
      def write(_link, frame), do: raise(ArgumentError, "cannot send " <> frame)
    end

    test "is not in the report of a crash that had it in its hand", ctx do
      log =
        capture_log(fn ->
          pid = connect(ctx, wire: Breaks)
          down = Process.monitor(pid)
          assert_receive {:DOWN, ^down, :process, ^pid, _why}
          Logger.flush()
        end)

      assert log =~ "ArgumentError while the token of the account was used"
      refute log =~ ctx.token
      refute log =~ "cannot send"
    end
  end

  # Tries from before the connection was there again may still wait to be read.
  defp asked_again(ctx) do
    case change(ctx, :reconnecting) do
      %{why: :asked} = said -> said
      _earlier -> asked_again(ctx)
    end
  end

  # A sign-in that Discord answers with `code`; why the process ended.
  defp ended_with(ctx, code) do
    Discord.play(ctx.token, refuses: code)
    pid = connect(ctx)
    down = Process.monitor(pid)
    assert_receive {:DOWN, ^down, :process, ^pid, reason}
    %{why: why} = change(ctx, :stopped)
    assert reason in [{:shutdown, {:stopped, why}}, :noproc]
    why
  end
end
