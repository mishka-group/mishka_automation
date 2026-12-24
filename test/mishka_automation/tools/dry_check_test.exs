# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.DryCheckTest do
  @moduledoc """
  Whether an action would take what a step hands it, asked without saving (#330): its own rules and
  policies speak, no hook of it runs, and what only a save can tell is said.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Test.DryDesk.Article
  alias MishkaAutomation.Tools.DryCheck

  defp asked(action, args, actor \\ %{}) do
    actor = Map.merge(%{test: self(), editor: true, name: "Mona"}, actor)
    tool = %{resource: Article, action: action, name: "articles:write", source: "The desk"}
    {answer, said} = DryCheck.check(tool, args, actor: actor)
    {answer, unmarked(said)}
  end

  test "what the action takes is accepted, and none of its hooks runs" do
    assert asked(:write, %{"title" => "Blue mugs"}) == {:accepts, "The desk would accept it."}
    assert_received :built
    refute_received :ran
    assert Ash.read!(Article, authorize?: false) == []
  end

  test "its own rule refuses in its own words" do
    assert {:refuses, said} = asked(:write, %{"title" => String.duplicate("Blue ", 9)})
    assert said =~ "The desk would refuse it:"
    assert said =~ "the title is too long"
  end

  test "an input it does not take is refused" do
    assert {:refuses, _said} = asked(:write, %{"colour" => "blue"})
    assert {:refuses, _said} = asked(:count, %{})
  end

  test "a rule that waits for the save and a unique value are said, never passed over" do
    assert {:accepts, said} = asked(:publish, %{"title" => "Mugs", "slug" => "mugs"})
    assert said =~ "one of its rules runs only when it is saved"
    assert said =~ "whether another one has the same slug"

    assert {:accepts, without} = asked(:publish, %{"title" => "Mugs"})
    refute without =~ "slug"
  end

  test "a person who may not is refused" do
    assert {:refuses, said} = asked(:write, %{"title" => "Mugs"}, %{editor: false})
    assert said =~ "the person it acts for may not do this"
  end

  test "an update reads its record, and one that is gone is refused" do
    kept = Ash.Seed.seed!(Article, %{title: "Mugs", owner: "Mona"})

    assert {:accepts, _said} = asked(:rename, %{"id" => kept.id, "title" => "Blue"})

    assert {:refuses, _said} =
             asked(:rename, %{"id" => kept.id, "title" => String.duplicate("b", 30)})

    assert {:refuses, _said} =
             asked(:rename, %{"id" => kept.id, "title" => "Blue"}, %{name: "Zed"})

    assert {:refuses, gone} = asked(:rename, %{"id" => Ash.UUID.generate(), "title" => "Blue"})
    assert gone =~ "there is no such record"
    assert Ash.get!(Article, kept.id, authorize?: false).title == "Mugs"
  end

  test "a read has nothing to refuse and is not checked" do
    assert {:unknown, _said} = asked(:read, %{})
  end
end
