# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.ReadableTest do
  @moduledoc """
  A draft that holds values of the wrong kind, read without them
  (`MishkaAutomation.Workflow.Readable`): each is set aside with its place and its sentence, comes
  back where it was, and never keeps the draft's problems from being read.
  """
  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.WrongDrafts
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomation.Workflow.Readable

  doctest Readable

  for {path, wrong, _part, words} <- wrong_kinds() do
    @path path
    @wrong wrong
    @words words

    test "#{Enum.join(path, ".")} as #{inspect(wrong)} is set aside, said and put back" do
      draft = wrong_draft(@path, @wrong)
      {read, [_one | _more] = unread} = Readable.split(draft)

      assert Readable.split(read) == {read, []}
      assert Readable.whole(read, unread) == draft
      assert {^read, ^unread} = read |> Readable.mark(unread) |> Readable.unmark()

      sentences = draft |> Readable.refusals() |> Enum.map(&unmarked/1)
      assert Enum.any?(sentences, &(&1 =~ @words))
      assert Readable.refusals(draft, draft) == []

      problems = draft |> DraftChange.problems() |> Enum.map(&unmarked(&1["message"]))
      assert Enum.any?(problems, &(&1 =~ @words))
    end
  end

  for {path, wrong, _part, words} <- not_allowed() do
    @path path
    @wrong wrong
    @words words

    test "#{Enum.join(path, ".")} as #{inspect(wrong)} stays where it is and is a problem" do
      draft = wrong_draft(@path, @wrong)

      assert {^draft, []} = Readable.split(draft)
      problems = draft |> DraftChange.problems() |> Enum.map(&unmarked(&1["message"]))
      assert Enum.any?(problems, &(&1 =~ @words))
    end
  end

  test "several values in one part, and one under another, all come back" do
    draft =
      draft()
      |> put_wrong(["steps", 0, "sandbox"], "run")
      |> put_wrong(["steps", 0, "retry"], %{"max_attempts" => "x", "backoff_seconds" => 5})
      |> put_wrong(["limits"], %{"max_steps" => "x", "max_items" => 5})

    {read, unread} = Readable.split(draft)

    assert Enum.sort(Enum.map(unread, & &1.path)) ==
             [["limits", "max_steps"], ["retry", "max_attempts"], ["sandbox"]]

    assert read["limits"] == %{"max_items" => 5}
    assert get_in(read, ["steps", Access.at(0), "retry"]) == %{"backoff_seconds" => 5}
    assert Readable.whole(read, unread) == draft
  end

  test "a key nobody knows beside it hides no value of the wrong kind, and stays" do
    draft =
      draft()
      |> put_wrong(["steps", 0, "needs"], "rest")
      |> put_wrong(["steps", 0, "settings"], "run")

    assert {read, [%{path: ["settings"], value: "run"}] = unread} = Readable.split(draft)
    assert %{"steps" => [%{"needs" => "rest"} | _rest]} = read
    assert Readable.whole(read, unread) == draft
  end

  test "a value set anew stays, and the one set aside in its place does not come back" do
    {read, unread} = ["steps", 0, "sandbox"] |> wrong_draft("run") |> Readable.split()
    mended = put_wrong(read, ["steps", 0, "sandbox"], %{"mode" => "run"})

    assert Readable.whole(mended, unread) == mended
  end

  test "a mark no reader of ours wrote is dropped" do
    draft = put_wrong(draft(), ["steps", 0, "unread"], [%{"path" => 7}, "x", %{"path" => ["a"]}])

    assert {read, []} = Readable.unmark(draft)
    assert read == draft()
  end
end
