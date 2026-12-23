# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Check.WorkTest do
  use ExUnit.Case, async: true

  alias MishkaRunner.Check.Work
  alias MishkaRunner.Envelope

  @fixture Path.expand("../../fixtures/check.json", __DIR__)

  test "a round is read from what the site signs" do
    assert {:ok, %Work{} = work} = @fixture |> File.read!() |> Envelope.read()
    assert work.patch.bytes == 1834

    assert [%{key: "test", needs: nil}, %{key: "format"}, %{needs: "mix help credo"}] =
             work.checks

    assert {work.first, work.round, work.box} == {"test", 1, "container"}
  end

  test "a field that is missing or of another kind makes it unreadable" do
    given = @fixture |> File.read!() |> JSON.decode!()

    for field <- Map.keys(given) -- ["kind", "first"],
        do: assert({field, Work.read(Map.delete(given, field))} == {field, :error})

    [check | _more] = given["checks"]

    for {field, value} <- [
          {"task", "../../outside"},
          {"repository", "http://code.test/shop"},
          {"repository", "https://me:secret@code.test/shop"},
          {"base", "--upload-pack=evil"},
          {"base", "main"},
          {"patch", %{"sha256" => "x", "bytes" => 1}},
          {"round", 0},
          {"minutes", "30"},
          {"setup", "mix deps.get"},
          {"checks", [Map.delete(check, "run")]},
          {"checks", [%{check | "seconds" => -1}]},
          {"checks", List.duplicate(check, 51)}
        ],
        do: assert({field, value, Work.read(%{given | field => value})} == {field, value, :error})
  end
end
