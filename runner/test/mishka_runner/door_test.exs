# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.DoorTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import MishkaRunner.Test.TlsHello

  alias MishkaRunner.Door

  @open "HTTP/1.1 200 Connection established\r\n\r\n"
  @not_you <<21, 3, 3, 2::16, 2, 112>>

  setup do
    # The path of a socket is short, and a test's own folder is not.
    folder = Path.join(System.tmp_dir!(), "door-#{System.unique_integer([:positive])}")
    File.mkdir_p!(folder)
    on_exit(fn -> File.rm_rf!(folder) end)

    listen = [:binary, ip: {127, 0, 0, 1}, active: false, exit_on_close: false]
    {:ok, host} = :gen_tcp.listen(0, listen)
    {:ok, port} = :inet.port(host)
    find = fn "hex.test" -> {:ok, [{{127, 0, 0, 1}, port}]} end
    %{folder: folder, host: host, find: find}
  end

  defp door(context, changes \\ []) do
    opts =
      Keyword.merge(
        [hosts: ["hex.test"]] ++ Map.to_list(Map.take(context, [:folder, :find])),
        changes
      )

    start_supervised!({Door, opts})
  end

  defp ask(%{folder: folder}, line) do
    {:ok, box} = :gen_tcp.connect({:local, Path.join(folder, "s")}, 0, [:binary, active: false])
    :ok = :gen_tcp.send(box, "#{line} HTTP/1.1\r\nhost: any\r\n\r\n")
    box
  end

  # All that is said until the other side ends.
  defp rest(socket, said \\ "") do
    case :gen_tcp.recv(socket, 0) do
      {:ok, more} -> rest(socket, said <> more)
      {:error, :closed} -> said
    end
  end

  test "a tunnel to a listed name carries both ways to the end of each side", context do
    door = door(context)
    box = ask(context, "CONNECT HEX.test:443")
    {:ok, host} = :gen_tcp.accept(context.host)
    assert {:ok, @open} = :gen_tcp.recv(box, byte_size(@open))

    big = :binary.copy("package ", 100_000)
    # A hello in two parts, the host's wish for another one, and then what only the two can read.
    <<half::binary-size(20), other::binary>> = one = hello("HEX.test", pieces: 2)
    :ok = :gen_tcp.send(box, half)
    :ok = :gen_tcp.send(box, other)
    assert {:ok, ^one} = :gen_tcp.recv(host, byte_size(one))
    :ok = :gen_tcp.send(host, "again")
    assert {:ok, "again"} = :gen_tcp.recv(box, 5)
    rest = change() <> hello("hex.test") <> record(23, "give me")
    :ok = :gen_tcp.send(box, rest)
    :ok = :gen_tcp.shutdown(box, :write)
    assert rest(host) == rest
    sending = Task.async(fn -> :gen_tcp.send(host, big) && :gen_tcp.close(host) end)
    assert rest(box) == big
    Task.await(sending)
    assert Door.refused(door) == []
  end

  test "a tunnel where nobody says anything is closed", context do
    door(context, quiet: 1)
    box = ask(context, "CONNECT hex.test:443")
    {:ok, host} = :gen_tcp.accept(context.host)
    assert rest(host) == ""
    assert rest(box) == @open
  end

  test "a tunnel is for the name it was asked for, and the host hears nothing before", context do
    door = door(context)

    for said <- [
          hello("other.test"),
          hello(nil),
          hello("hex.test", more: [{0xFE0D, "hidden"}]),
          change() <> hello("hex.test"),
          "SSH-2.0-any\r\n"
        ] do
      log =
        capture_log(fn ->
          box = ask(context, "CONNECT hex.test:443")
          {:ok, host} = :gen_tcp.accept(context.host)
          :ok = :gen_tcp.send(box, said)
          assert rest(box) == @open <> @not_you
          assert rest(host) == ""
        end)

      assert log =~ "A tunnel to hex.test was closed"
    end

    assert Door.refused(door) == [%{"host" => "other.test", "times" => 1}]
  end

  test "a second hello for another name closes it too", context do
    door = door(context)
    first = hello("hex.test")

    log =
      capture_log(fn ->
        box = ask(context, "CONNECT hex.test:443")
        {:ok, host} = :gen_tcp.accept(context.host)
        :ok = :gen_tcp.send(box, first <> change() <> hello("other.test"))
        assert rest(box) == @open <> @not_you
        assert rest(host) == first <> change()
      end)

    assert log =~ "was closed"
    assert Door.refused(door) == [%{"host" => "other.test", "times" => 1}]
  end

  test "the questions that are read at once have an end together", context do
    door = door(context)
    test = self()

    holder =
      spawn(fn ->
        send(test, {:held, Door.hold(door, 100_000_000)})
        Process.sleep(:infinity)
      end)

    assert_receive {:held, :ok}
    assert Door.hold(door, 30_000_000) == :full
    assert Door.hold(door, 20_000_000) == :ok

    ref = Process.monitor(holder)
    Process.exit(holder, :kill)
    assert_receive {:DOWN, ^ref, :process, _pid, _why}
    # The door has the same message by now, since it asked for it first.
    assert Door.hold(door, 100_000_000) == :ok
  end

  test "nothing else is reached, and the names are counted", context do
    door = door(context)

    for {line, says} <- [
          {"CONNECT other.test:443", ~S(does not let this box reach \"other.test\")},
          {"CONNECT other.test:443", "does not let"},
          {"CONNECT sub.hex.test:443", "does not let"},
          {"CONNECT 127.0.0.1:443", "does not let"},
          {"CONNECT [::1]:443", ""},
          {"CONNECT hex.test:22", "Only https://"},
          {"GET http://hex.test/", "Only https://"},
          {"GET /", "Only https://"}
        ] do
      said = context |> ask(line) |> rest()
      assert {line, "HTTP/1.1 403 Forbidden"} == {line, said |> String.split("\r\n") |> hd()}
      assert said =~ says
    end

    assert Door.refused(door) == [
             %{"host" => "other.test", "times" => 2},
             %{"host" => "sub.hex.test", "times" => 1}
           ]

    assert :gen_tcp.accept(context.host, 0) == {:error, :timeout}
  end

  test "no more than twenty names are kept", context do
    door = door(context)
    for n <- 1..25, do: context |> ask("CONNECT n#{n}.test:443") |> rest()
    assert door |> Door.refused() |> Enum.map(& &1["times"]) == List.duplicate(1, 20)
  end

  test "a listed name that leads into this machine's own network is not reached", context do
    door(context, hosts: ["localhost"], find: &Door.find/1)

    log =
      capture_log(fn ->
        assert context |> ask("CONNECT localhost:443") |> rest() =~ "localhost was not reached."
      end)

    assert log =~ "nothing_found"
  end

  test "an address of this machine is near, and one out in the world is not" do
    assert {:ok, [{{127, 0, 0, 1}, 443}]} = Door.near("127.0.0.1")
    assert Door.near("8.8.8.8") == {:error, :nothing_found}
    assert {:ok, [{{8, 8, 8, 8}, 443}]} = Door.find("8.8.8.8")
  end

  test "what is no address out in the world" do
    for own <- [
          {0, 0, 0, 0},
          {10, 1, 2, 3},
          {100, 64, 0, 1},
          {127, 0, 0, 1},
          {169, 254, 169, 254},
          {172, 31, 0, 1},
          {192, 168, 1, 1},
          {224, 0, 0, 1},
          {255, 255, 255, 255},
          {0, 0, 0, 0, 0, 0, 0, 1},
          {0, 0, 0, 0, 0, 0xFFFF, 0x7F00, 1},
          {0x64, 0xFF9B, 0, 0, 0, 0, 0x0A00, 1},
          {0x2002, 0x0A00, 1, 0, 0, 0, 0, 1},
          {0xFC00, 0, 0, 0, 0, 0, 0, 1},
          {0xFE80, 0, 0, 0, 0, 0, 0, 1}
        ],
        do: refute(Door.public?(own), inspect(own))

    for out <- [
          {8, 8, 8, 8},
          {140, 82, 121, 4},
          {172, 32, 0, 1},
          {0x2A04, 0x4E42, 0, 0, 0, 0, 0, 0x347}
        ],
        do: assert(Door.public?(out), inspect(out))
  end

  test "what is not a question closes, and the door stays open", context do
    door(context)

    {:ok, box} =
      :gen_tcp.connect({:local, Path.join(context.folder, "s")}, 0, [:binary, active: false])

    :ok = :gen_tcp.send(box, <<22, 3, 1, 0, 5, "hello", 13, 10, 13, 10>>)
    assert rest(box) == ""
    assert context |> ask("GET /") |> rest() =~ "403"
  end

  test "it closes with the process that opened it, also when that ends well", context do
    opts = [folder: context.folder, hosts: []]
    {:ok, door} = Task.await(Task.async(fn -> Door.start_link(opts) end))
    ref = Process.monitor(door)
    assert_receive {:DOWN, ^ref, :process, _pid, _why}

    assert unanswered?(context)
  end

  # The system may let one in for as long as it takes to close the socket, and then cuts it off.
  defp unanswered?(%{folder: folder}) do
    case :gen_tcp.connect({:local, Path.join(folder, "s")}, 0, [:binary, active: false]) do
      {:ok, box} ->
        _sent = :gen_tcp.send(box, "GET / HTTP/1.1\r\nhost: any\r\n\r\n")
        rest(box) == ""

      {:error, _gone} ->
        true
    end
  end

  test "a path that is too long for a socket makes no door", context do
    folder = Path.join(context.folder, String.duplicate("long", 40))
    File.mkdir_p!(folder)

    assert capture_log(fn ->
             assert Door.start_link(folder: folder, hosts: []) == :ignore
           end) =~ "was not made"
  end
end
