# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door.SumsTest do
  use ExUnit.Case, async: true

  alias MishkaRunner.Door.Sums

  @fixture Path.expand("../../../../test/fixtures/coding/report.json", __DIR__)
  @small %{model: "small", in: 1.0, out: 5.0, cache_read: 0.1, cache_write: 1.25}
  @plain %{model: "plain", in: 2.0, out: 4.0, cache_read: nil, cache_write: nil}

  defp used(changes),
    do: Map.merge(%{in: 0, out: 0, cache_read: 0, cache_write: 0}, Map.new(changes))

  defp called(sums, model, used),
    do: sums |> Sums.open(:one, model, Sums.most(10, 10)) |> Sums.close(:one, used(used))

  test "each kind of token has its price, and one without a price counts at the dearest there is" do
    sums = Sums.new([@small, @plain])
    million = 1_000_000

    for {kind, dollars} <- [in: 1.0, out: 5.0, cache_read: 0.1, cache_write: 1.25],
        do: assert(sums |> called("small", [{kind, million}]) |> Sums.spent() == dollars)

    assert sums |> called("plain", cache_read: million) |> Sums.spent() == 2.0
    assert sums |> called("plain", cache_write: million) |> Sums.spent() == 5.0
  end

  test "they are told as the report names them, and go on from what was kept" do
    fixture = @fixture |> File.read!() |> JSON.decode!()

    sums =
      [@small]
      |> Sums.new()
      |> called("small", in: 2_000, out: 100)
      |> called("small", in: 100, cache_read: 50)
      |> Sums.refuse("host", "paste.test")
      |> Sums.refuse("host", "paste.test")

    said = Sums.said(sums)
    assert [tokens] = said["tokens"]
    assert %{"model" => "small", "calls" => 2, "in" => 2_100, "cache_read" => 50} = tokens
    assert Map.keys(tokens) == Map.keys(hd(fixture["tokens"]))
    assert [%{"times" => 2} = refused] = said["refused"]
    assert Map.keys(refused) == Map.keys(hd(fixture["refused"]))

    kept = sums |> Sums.dump() |> JSON.encode!() |> JSON.decode!()
    assert [@small] |> Sums.new() |> Sums.read(kept) |> Sums.said() == said
  end

  test "a call that was open when the program died is counted at its most" do
    kept =
      [@small] |> Sums.new() |> Sums.open(:one, "small", Sums.most(1_000, 200)) |> Sums.dump()

    sums = [@small] |> Sums.new() |> Sums.read(kept)

    assert [%{"calls" => 1, "in" => 1_000, "out" => 200}] = Sums.said(sums)["tokens"]
    assert Sums.spent(sums) == 0.002
  end

  test "what an answer leaves out counts at the most, and one never given at nothing" do
    open = [@small] |> Sums.new() |> Sums.open(:one, "small", Sums.most(1_000, 200))

    assert [%{"in" => 7, "out" => 200}] = Sums.said(Sums.close(open, :one, %{in: 7}))["tokens"]
    assert Sums.close(open, :one, :nothing) == Sums.new([@small])
    assert open |> Sums.close(:one, :nothing) |> Sums.close(:one, %{in: 7}) == Sums.new([@small])
  end

  test "a limit in dollars lets one call pass it, and no second beside it" do
    most = Sums.most(0, 1_000_000)
    sums = Sums.new([@small], 1)

    # Alone it may go, though it could cost five times the limit.
    assert Sums.room(sums, "small", most) == :go
    open = Sums.open(sums, :one, "small", most)
    assert Sums.room(open, "small", Sums.most(1, 1)) == :wait

    assert open |> Sums.close(:one, used(out: 1_000)) |> Sums.room("small", most) == :go
    over = Sums.close(open, :one, used(out: 200_000))
    assert Sums.room(over, "small", most) == {:refuse, "It reached the most it may cost."}
  end

  test "without a price a limit cannot be kept, and without a limit no price is needed" do
    most = Sums.most(1, 1)

    assert {:refuse, "No price is known for other" <> _rest} =
             Sums.room(Sums.new([@small], 1), "other", most)

    assert Sums.room(Sums.new(), "other", most) == :go
    assert Sums.new() |> called("other", in: 5) |> Sums.said() |> Map.fetch!("spent") == nil
  end

  test "once what was spent is not known, nothing more goes out under a limit" do
    sums = [@small] |> Sums.new(1) |> called("other", in: 5)
    assert Sums.spent(sums) == nil
    assert Sums.over?(sums)
    assert {:refuse, "It reached the most" <> _rest} = Sums.room(sums, "small", Sums.most(1, 1))
  end

  test "no more than twenty names are told" do
    sums = Enum.reduce(1..30, Sums.new(), &Sums.refuse(&2, "host", "h#{&1}.test"))
    assert Enum.count(Sums.said(sums)["refused"]) == 20
  end
end
