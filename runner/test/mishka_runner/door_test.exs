# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.DoorTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias MishkaRunner.Door

  @open "HTTP/1.1 200 Connection established\r\n\r\n"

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
    :ok = :gen_tcp.send(box, "give me")
    :ok = :gen_tcp.shutdown(box, :write)
    assert rest(host) == "give me"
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

    assert {:error, _gone} =
             :gen_tcp.connect({:local, Path.join(context.folder, "s")}, 0, [:binary])
  end

  test "a path that is too long for a socket makes no door", context do
    folder = Path.join(context.folder, String.duplicate("long", 40))
    File.mkdir_p!(folder)

    assert capture_log(fn ->
             assert Door.start_link(folder: folder, hosts: []) == :ignore
           end) =~ "was not made"
  end
end
