# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.AuthLogTest do
  @moduledoc """
  The key of a call in flight kept out of the log (`MishkaAutomation.AI.Auth.unlogged/2` and its
  primary `:logger` filter, #256): which events it reads (ReqLLM's, Finch's, Req's, Mint's and
  crash reports, by their metadata) and which it passes on at once, every shape of message it
  cuts, the key leaving the table however its call ends, the filter in place before any key and
  again after `:logger` dropped it, and the table kept by its heir when its owner is killed and by
  its owner when the heir stops. Not async: it stops the owner, the heir and the filter, which
  every call of the node shares.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias MishkaAutomation.AI.Auth
  alias MishkaAutomation.AI.Said

  @req_llm %{application: :req_llm, mfa: {ReqLLM.Streaming.Failure, :log, 1}, domain: [:elixir]}

  defp secret, do: "sk-test-logged/#{System.unique_integer([:positive])}+key"
  defp rows(pid), do: :ets.lookup(Auth, pid)
  defp filtered?, do: List.keymember?(:logger.get_primary_config().filters, Auth, 0)
  defp event(msg, meta \\ @req_llm), do: %{level: :warning, msg: msg, meta: meta}

  # Automation turns ReqLLM's line of a failed call off when it starts; the cut stands under it.
  defp failure_line_on do
    Logger.put_module_level(ReqLLM.Streaming.Failure, :all)
    on_exit(fn -> Logger.put_module_level(ReqLLM.Streaming.Failure, :none) end)
  end

  # A process holding `secret` in flight until it is sent `:done`; answers once its key is held.
  defp holding(secret) do
    test = self()

    pid =
      spawn(fn ->
        Auth.unlogged(secret, fn ->
          send(test, {:held, self()})

          receive do
            :done -> :ok
          end
        end)
      end)

    assert_receive {:held, ^pid}
    pid
  end

  # Kills `pid` and waits until the owner has handled its `:DOWN`, read from a trace of the
  # owner's messages.
  defp kill_and_forget(pid) do
    owner = Process.whereis(Auth)
    _watched = :sys.get_state(owner)
    1 = :erlang.trace(owner, true, [:receive])

    try do
      Process.exit(pid, :kill)
      assert_receive {:trace, ^owner, :receive, {:DOWN, _ref, :process, ^pid, :killed}}
      _handled = :sys.get_state(owner)
    after
      :erlang.trace(owner, false, [:receive])
    end
  end

  # Runs `fun` with `pid`'s received messages traced to the test, so a test waits on what it got.
  defp tracing(pid, fun) do
    1 = :erlang.trace(pid, true, [:receive])

    try do
      fun.()
    after
      :erlang.trace(pid, false, [:receive])
    end
  end

  describe "the events it reads" do
    test "ReqLLM's and Req's own log calls carry their application, as the filter reads it" do
      failure_line_on()
      test = self()

      peek = fn event, _config ->
        send(test, {:meta, event.meta})
        event
      end

      :ok = :logger.add_primary_filter(:auth_log_test_peek, {peek, nil})

      try do
        capture_log([level: :debug], fn ->
          ReqLLM.Streaming.Failure.log(%ReqLLM.Error.API.Request{status: 400, reason: "no"})

          Req.get!("http://localhost/",
            plug: &Plug.Conn.send_resp(&1, 500, "down"),
            retry: :transient,
            retry_delay: 0,
            max_retries: 1
          )
        end)
      after
        :logger.remove_primary_filter(:auth_log_test_peek)
      end

      assert_received {:meta, %{application: :req_llm, mfa: {ReqLLM.Streaming.Failure, _f, _a}}}
      assert_received {:meta, %{application: :req}}
    end

    test "a line of any other code, with a key in flight, is passed on as it is, unread" do
      secret = secret()

      own =
        event({:string, "SQL: #{secret}"}, %{application: :mishka_automation, domain: [:elixir]})

      bare = event({:string, "Bare: #{secret}"}, %{})
      progress = %{event({:report, %{secret: secret}}, %{domain: [:otp, :sasl]}) | level: :info}

      Auth.unlogged(secret, fn ->
        assert Auth.log_filter(own, Auth) == own
        assert Auth.log_filter(bare, Auth) == bare
        assert Auth.log_filter(progress, Auth) == progress
      end)
    end

    test "a ReqLLM line, or none in flight, with no key in it is passed on as it is" do
      line = event({:string, "Nothing secret."})

      assert Auth.log_filter(line, Auth) == line
      assert Auth.unlogged("sk-test-held", fn -> Auth.log_filter(line, Auth) end) == line
      assert Auth.log_filter(line, :no_such_table) == line
    end
  end

  describe "every shape of message is cut" do
    test "ReqLLM's stream-failure warning with the key, as it is and URL-encoded" do
      secret = secret()
      encoded = URI.encode_www_form(secret)

      failed = %ReqLLM.Error.API.Request{
        status: 400,
        reason: "API key #{secret} not valid",
        response_body: %{"message" => "API key #{encoded} not valid"}
      }

      failure_line_on()

      log =
        capture_log([level: :debug], fn ->
          Auth.unlogged(secret, fn -> ReqLLM.Streaming.Failure.log(failed) end)
        end)

      assert log =~ "Streaming provider/API request failed"
      assert log =~ "API key [key] not valid"
      refute log =~ secret
      refute log =~ encoded
    end

    test "text, a lazy line, another process's line, a format's arguments and a report" do
      secret = secret()
      encoded = URI.encode_www_form(secret)

      log =
        capture_log([level: :debug], fn ->
          assert :answered =
                   Auth.unlogged(secret, fn ->
                     :logger.warning("Here: #{secret} and #{encoded}", %{application: :req_llm})

                     :logger.warning(fn :lazy -> "Lazy: #{secret}" end, :lazy, %{
                       application: :finch
                     })

                     Task.async(fn ->
                       :logger.error("Elsewhere: #{inspect(%{key: secret})}", %{application: :req})
                     end)
                     |> Task.await()

                     :logger.warning(~c"Erlang: ~s", [secret], %{application: :mint})
                     :logger.error(%{headers: [{"x-api-key", secret}]}, %{domain: [:otp]})
                     :answered
                   end)
        end)

      refute log =~ secret
      refute log =~ encoded
      assert log =~ "Here: [key] and [key]"
      assert log =~ "Lazy: [key]"
      assert log =~ "Elsewhere: %{key: \"[key]\"}"
      assert log =~ "Erlang: [key]"
      assert log =~ "[key]"
    end

    test "a report keeps its shape, a struct inside it included" do
      secret = secret()
      failed = %ReqLLM.Error.API.Request{status: 400, reason: "key #{secret}"}
      report = event({:report, %{error: failed, headers: [{"x-api-key", secret}], n: 1}})

      assert %{msg: {:report, %{error: %ReqLLM.Error.API.Request{reason: "key [key]"}} = cut}} =
               Auth.unlogged(secret, fn -> Auth.log_filter(report, Auth) end)

      assert cut.headers == [{"x-api-key", "[key]"}]
      assert cut.n == 1
    end

    test "a line that is not valid UTF-8 has the key cut, and the filter stays" do
      secret = secret()
      line = event({:string, <<255, 254, "key ", secret::binary, " end">>})

      assert %{msg: {:string, cut}} = Auth.unlogged(secret, fn -> Auth.log_filter(line, Auth) end)
      assert String.valid?(cut)
      assert cut =~ "key [key] end"
      refute cut =~ secret

      capture_log([level: :debug], fn ->
        Auth.unlogged(secret, fn ->
          :logger.warning(<<255, 254, secret::binary>>, %{application: :req_llm})
        end)
      end)

      assert filtered?()
    end

    test "a message that is no text at all ([:atom]) is passed on, and the filter stays" do
      line = event({:string, [:atom]})

      assert Auth.unlogged(secret(), fn -> Auth.log_filter(line, Auth) end) == line

      capture_log([level: :debug], fn ->
        Auth.unlogged(secret(), fn ->
          :logger.log(:warning, [:atom], %{application: :req_llm})
          :logger.log(:warning, [:atom])
        end)
      end)

      assert filtered?()
    end

    test "the key in the metadata is cut: an exception in crash_reason and its stacktrace" do
      secret = secret()
      error = %RuntimeError{message: "key #{secret} refused"}
      stacktrace = [{ReqLLM, :stream_text, [%{api_key: secret}], [file: ~c"lib/req_llm.ex"]}]
      meta = Map.put(@req_llm, :crash_reason, {error, stacktrace})
      crash = %{event({:report, %{label: :crash}}, %{domain: [:otp]}) | level: :error}
      crash = %{crash | meta: Map.put(crash.meta, :crash_reason, {error, stacktrace})}

      assert %{msg: {:string, "Task failed"}, meta: %{crash_reason: {cut, [entry]}} = cut_meta} =
               Auth.unlogged(secret, fn ->
                 Auth.log_filter(event({:string, "Task failed"}, meta), Auth)
               end)

      assert cut == %RuntimeError{message: "key [key] refused"}
      assert {ReqLLM, :stream_text, [%{api_key: "[key]"}], [file: ~c"lib/req_llm.ex"]} = entry
      assert cut_meta.application == :req_llm

      assert %{meta: %{crash_reason: {%RuntimeError{message: "key [key] refused"}, _trace}}} =
               Auth.unlogged(secret, fn -> Auth.log_filter(crash, Auth) end)
    end

    test "an event with no key is answered as it is, not copied" do
      line = event({:report, %{error: %RuntimeError{message: "no key"}, n: 1}})

      assert Auth.unlogged(secret(), fn -> :erts_debug.same(Auth.log_filter(line, Auth), line) end)
    end

    test "a table it cannot read while it holds a key drops the event and never raises" do
      test = self()

      keeper =
        spawn(fn ->
          :auth_log_test_private = :ets.new(:auth_log_test_private, [:named_table, :private])
          true = :ets.insert(:auth_log_test_private, {self(), make_ref(), Said.pattern("sk-1")})
          send(test, :made)

          receive do
            :done -> :ok
          end
        end)

      assert_receive :made

      try do
        assert :ets.info(:auth_log_test_private, :size) == 1
        assert Auth.log_filter(event({:string, "key sk-1"}), :auth_log_test_private) == :stop
      after
        send(keeper, :done)
      end
    end

    test "chardata of code points and bytes, and an improper list, are read whole" do
      secret = secret()
      line = event({:string, [~c"key ", secret, ?\s | "end"]})

      assert %{msg: {:string, "key [key] end"}} =
               Auth.unlogged(secret, fn -> Auth.log_filter(line, Auth) end)
    end
  end

  describe "the key leaves the table" do
    test "when its call answers, raises or throws" do
      Auth.unlogged(secret(), fn -> assert [_held] = rows(self()) end)
      assert rows(self()) == []

      assert_raise RuntimeError, fn -> Auth.unlogged(secret(), fn -> raise "failed" end) end
      assert rows(self()) == []

      assert catch_throw(Auth.unlogged(secret(), fn -> throw(:failed) end)) == :failed
      assert rows(self()) == []

      assert catch_exit(Auth.unlogged(secret(), fn -> exit(:failed) end)) == :failed
      assert rows(self()) == []
    end

    test "and what it raised, threw or exited with goes on without the key, so its job may log it" do
      secret = secret()

      raised =
        try do
          Auth.unlogged(secret, fn ->
            [api_key: secret, model: "m"] |> Map.new() |> Map.fetch!(:nothing)
          end)
        rescue
          error -> {error, __STACKTRACE__}
        end

      assert {%KeyError{key: :nothing, term: %{model: "m"}}, [_ | _]} = raised
      refute inspect(raised, limit: :infinity) =~ secret

      # A stacktrace holds the arguments of a call that was refused them.
      badarg =
        try do
          Auth.unlogged(secret, fn -> :binary.copy(secret, -1) end)
        rescue
          error -> {error, __STACKTRACE__}
        end

      assert {%ArgumentError{}, [{:binary, :copy, [_cut, -1], _at} | _]} = badarg
      refute inspect(badarg, limit: :infinity) =~ secret

      assert {:key, _cut} =
               thrown = catch_throw(Auth.unlogged(secret, fn -> throw({:key, secret}) end))

      refute inspect(thrown) =~ secret

      exited =
        catch_exit(Auth.unlogged(secret, fn -> exit({:key, URI.encode_www_form(secret)}) end))

      refute inspect(exited) =~ URI.encode_www_form(secret)
    end

    test "when its process is killed" do
      pid = holding(secret())
      assert [_held] = rows(pid)

      kill_and_forget(pid)
      assert rows(pid) == []
    end

    test "with its owner killed, the heir keeps the table with every key cut, and no error is logged" do
      secret = secret()
      pid = holding(secret)
      owner = Process.whereis(Auth)
      heir = Process.whereis(Auth.Heir)

      log =
        capture_log(fn ->
          tracing(heir, fn ->
            Process.exit(owner, :kill)
            assert_receive {:trace, ^heir, :receive, {:"ETS-TRANSFER", Auth, ^owner, nil}}
          end)

          _handled = :sys.get_state(heir)
          _told = :sys.get_state(MishkaAutomation.Engine.Instances)
        end)

      refute log =~ "unexpected message"
      refute log =~ "ETS-TRANSFER"
      assert :ets.info(Auth, :owner) == heir
      assert [_held] = rows(pid)

      assert %{msg: {:string, "key [key]"}} =
               Auth.log_filter(event({:string, "key #{secret}"}), Auth)

      # The owner the next call starts has the table back and watches its callers again.
      assert Auth.unlogged(secret(), fn -> :ets.info(Auth, :owner) end) == Process.whereis(Auth)
      assert :ets.info(Auth, :heir) == heir

      kill_and_forget(pid)
      assert rows(pid) == []
    end

    test "with its heir stopped, the owner keeps the table, and the heir started again is its heir" do
      secret = secret()
      pid = holding(secret)
      owner = Process.whereis(Auth)
      heir = Process.whereis(Auth.Heir)
      ref = Process.monitor(heir)

      # Stopped and started by its supervisor's own calls: a kill would count towards the restarts
      # of the extension's whole tree in a repeated run.
      :ok = Supervisor.terminate_child(MishkaAutomation.Supervisor, Auth.Heir)
      assert_receive {:DOWN, ^ref, :process, ^heir, _why}

      assert :ets.info(Auth, :owner) == owner
      assert [_held] = rows(pid)

      assert %{msg: {:string, "key [key]"}} =
               Auth.log_filter(event({:string, "key #{secret}"}), Auth)

      tracing(owner, fn ->
        {:ok, started} = Supervisor.restart_child(MishkaAutomation.Supervisor, Auth.Heir)
        assert_receive {:trace, ^owner, :receive, {:"$gen_cast", {:heir, ^started}}}
        _handled = :sys.get_state(owner)
        assert :ets.info(Auth, :heir) == started
      end)

      # The owner killed next leaves the table to the new heir.
      started = Process.whereis(Auth.Heir)

      capture_log(fn ->
        tracing(started, fn ->
          Process.exit(owner, :kill)
          assert_receive {:trace, ^started, :receive, {:"ETS-TRANSFER", Auth, ^owner, nil}}
        end)
      end)

      assert [_held] = rows(pid)
      assert Auth.unlogged(secret(), fn -> :sent end) == :sent

      kill_and_forget(pid)
      assert rows(pid) == []
    end
  end

  describe "a call" do
    test "never waits on the owner: 50 at once answer while it is suspended" do
      Auth.unlogged(secret(), fn -> :warm end)
      owner = Process.whereis(Auth)
      :ok = :sys.suspend(owner)

      try do
        results =
          1..50
          |> Enum.map(fn n -> Task.async(fn -> Auth.unlogged(secret(), fn -> n end) end) end)
          |> Task.await_many()

        assert results == Enum.to_list(1..50)
      after
        :sys.resume(owner)
      end

      # Each task's row left with its call; the owner's casts are handled once it resumes.
      _handled = :sys.get_state(owner)
      assert :ets.info(Auth, :size) == 0
    end
  end

  describe "the filter" do
    test "is added again when :logger dropped it" do
      Auth.unlogged(secret(), fn -> assert filtered?() end)
      :ok = :logger.remove_primary_filter(Auth)
      refute filtered?()

      Auth.unlogged(secret(), fn -> assert filtered?() end)
    end

    test "is in place for 300 first calls at once" do
      owner = Process.whereis(Auth)

      if owner do
        capture_log(fn ->
          :ok = DynamicSupervisor.terminate_child(MishkaAutomation.Engine.Instances, owner)
        end)
      end

      # The table its heir kept goes too, as on a node that never made a call.
      if :ets.whereis(Auth) != :undefined, do: :ets.delete(Auth)
      _removed = :logger.remove_primary_filter(Auth)

      results =
        1..300
        |> Enum.map(fn _n -> Task.async(fn -> Auth.unlogged(secret(), &filtered?/0) end) end)
        |> Task.await_many()

      assert Enum.all?(results)
      assert length(results) == 300
    end
  end
end
