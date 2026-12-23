# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.PairingTest do
  use ExUnit.Case, async: true

  import Bitwise

  alias MishkaRunner.Pairing
  alias MishkaRunner.Test.StandInSite

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir}, do: %{home: Path.join(tmp_dir, "home")}

  defp rights(path), do: File.stat!(path).mode &&& 0o777

  test "it is kept for its user alone and read again", %{home: home} do
    pairing = StandInSite.new().pairing
    assert Pairing.read(home) == :none
    assert Pairing.keep(pairing, home) == :ok
    assert rights(home) == 0o700
    assert rights(Path.join(home, "pairing")) == 0o600
    assert Pairing.read(home) == {:ok, pairing}

    Pairing.forget(home)
    assert Pairing.read(home) == :none
  end

  test "a key others can read is refused", %{home: home} do
    Pairing.keep(StandInSite.new().pairing, home)
    File.chmod!(Path.join(home, "pairing"), 0o640)
    assert Pairing.read(home) == {:error, :open_to_others}
  end

  test "looking at it does not show the key" do
    pairing = StandInSite.new().pairing
    refute inspect(pairing) =~ pairing.key
  end

  test "a key goes only over HTTPS, or to this machine" do
    assert Pairing.site("https://shop.example.com/admin?x=1") == {:ok, "https://shop.example.com"}
    assert Pairing.site("http://localhost:4030") == {:ok, "http://localhost:4030"}

    for wrong <- [
          "http://shop.example.com",
          "http://localhost.example.com",
          "https://me@shop.example.com",
          "shop.example.com",
          "https://",
          "file:///etc/passwd"
        ],
        do: assert({wrong, Pairing.site(wrong)} == {wrong, :error})
  end
end
