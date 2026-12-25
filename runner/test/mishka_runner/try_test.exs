# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.TryTest do
  use ExUnit.Case, async: true

  alias MishkaRunner.{Door.Sums, Envelope, Try}
  alias MishkaRunner.Test.StandInSite

  @fixture Path.expand("../../../test/fixtures/coding/report.json", __DIR__)

  setup do
    work = StandInSite.work(StandInSite.new())
    {:ok, envelope} = Envelope.read(work.body)
    %{try: Try.new(work.body, envelope, 0)}
  end

  test "a report has the fields of the one both sides are tested against", %{try: try} do
    fixture = @fixture |> File.read!() |> JSON.decode!()
    report = try |> Try.say("Hello") |> Try.report()

    assert Map.keys(report) |> Enum.sort() ==
             (Map.keys(fixture) ++ ["ended", "why"]) |> Enum.uniq() |> Enum.sort()

    assert Map.keys(hd(report["lines"])) == Map.keys(hd(fixture["lines"]))
  end

  test "its sums are kept as the report names them, and a try without them is read", context do
    %{try: try} = context
    fixture = @fixture |> File.read!() |> JSON.decode!()
    folder = Path.join(System.tmp_dir!(), "try-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf(folder) end)

    Try.keep(try, folder)
    assert {:ok, %{tokens: [], spent: nil, refused: []}} = Try.read(folder)

    # What the door says is what a try takes.
    said = Map.take(fixture, Map.keys(Sums.said(Sums.new())))
    try |> Try.counted(said) |> Try.keep(folder)
    {:ok, kept} = Try.read(folder)

    assert kept |> Try.report() |> Map.take(~w(tokens spent refused)) ==
             Map.take(fixture, ~w(tokens spent refused))
  end

  test "a long text is several lines and a blank one is none", %{try: try} do
    try = try |> Try.say("  \n ") |> Try.say(String.duplicate("é", 4_001))

    assert [1, 2, 3] = Enum.map(try.unsent, & &1["number"])
    assert [2_000, 2_000, 1] = Enum.map(try.unsent, &String.length(&1["text"]))
  end

  test "many lines go in several reports, the end with the last", %{try: try} do
    try = Enum.reduce(1..201, try, &Try.say(&2, "line #{&1}"))
    try = %{try | ended: "done"}

    first = Try.report(try)
    assert {length(first["lines"]), first["ended"]} == {200, nil}

    last = try |> Try.taken(first) |> Try.report()
    assert {length(last["lines"]), last["ended"]} == {1, "done"}
    assert hd(last["lines"])["number"] == 201
  end
end
