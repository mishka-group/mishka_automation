# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door.HelloTest do
  use ExUnit.Case, async: true

  import MishkaRunner.Test.TlsHello

  alias MishkaRunner.Door.Hello

  test "a hello names its host, also in several records, and what comes after it is left" do
    for pieces <- [1, 3] do
      said = hello("HEX.test", pieces: pieces)
      assert Hello.next(said <> "rest") == {:hello, "hex.test", said, "rest"}

      # Every beginning of it is too little to say.
      for bytes <- 0..(byte_size(said) - 1),
          do: assert({bytes, Hello.next(binary_part(said, 0, bytes))} == {bytes, :more})
    end
  end

  test "the hello of a real program is read" do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}, active: false])
    {:ok, port} = :inet.port(listen)
    options = [server_name_indication: ~c"hex.test", verify: :verify_none, log_level: :none]
    program = Task.async(fn -> :ssl.connect({127, 0, 0, 1}, port, options) end)
    {:ok, socket} = :gen_tcp.accept(listen)
    assert {:hello, "hex.test", _hello, ""} = heard(socket, "")
    :gen_tcp.close(socket)
    assert {:error, _closed} = Task.await(program)
  end

  defp heard(socket, said) do
    {:ok, more} = :gen_tcp.recv(socket, 0, 5_000)
    with :more <- Hello.next(said <> more), do: heard(socket, said <> more)
  end

  test "one that names nobody, two hosts, or hides whom it wants is none" do
    name = {0, <<11::16, 0, 8::16, "two.test">>}

    for said <- [
          hello(nil),
          hello("hex.test", more: [name]),
          hello(nil, more: [{0, <<22::16, 0, 8::16, "hex.test", 0, 8::16, "two.test">>}]),
          hello(nil, more: [{0, <<11::16, 1, 8::16, "hex.test">>}]),
          hello("hex.test", more: [{0xFE0D, <<0>>}]),
          hello("hex.test", more: [{42, ""}]),
          # More than one message, a length nobody has, an empty record, another version.
          record(22, binary_part(hello("hex.test"), 5, byte_size(hello("hex.test")) - 5) <> "x"),
          record(22, <<1, 70_000::24>>),
          record(22, ""),
          <<22, 2, 0, 0, 5>>
        ],
        do: assert({said, Hello.next(said)} == {said, :error})
  end

  test "the words after it" do
    assert Hello.next(change() <> "x") == {:change, change(), "x"}
    assert Hello.next(binary_part(change(), 0, 3)) == :more
    assert Hello.next(record(23, "data")) == :over
    assert Hello.next(record(22, <<16, 0, 0, 1, 1>>)) == :over
    assert Hello.next("GET / HTTP/1.1") == :over
  end
end
