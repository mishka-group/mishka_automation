# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.StoryTest do
  @moduledoc """
  The numbered lines that say what a draft does (`MishkaAutomation.Builder.Story`, #446), read from
  drafts of each shape: a branch, a loop, a condition, a group for each item, steps at the same time,
  two starts, a start no pipe leaves, a long one and an empty one.
  """
  # The step types are plugins on a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.Story
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaCmsBuilder.Graph

  @labels [%{"key" => "bad_words", "means" => "Bad"}, %{"key" => "clean", "means" => "Clean"}]

  defp story(draft) do
    {:ok, graph} =
      %{"triggers" => [%{"type" => "webhook"}], "steps" => [], "pipes" => []}
      |> Map.merge(draft)
      |> Document.to_graph()
      |> Graph.builder()

    graph |> Graph.dump() |> Story.of()
  end

  defp says(draft),
    do: for(line <- story(draft), do: String.duplicate("  ", line["level"]) <> line["says"])

  defp group(key, more \\ %{}), do: Map.merge(%{"key" => key, "name" => key}, more)
  defp pipe(from, to, more \\ %{}), do: Map.merge(%{"from" => from, "to" => to}, more)

  defp wait(id, group),
    do: %{
      "id" => id,
      "name" => id,
      "group" => group,
      "type" => "delay",
      "settings" => %{"seconds" => 5}
    }

  defp sort(group, more \\ %{}),
    do:
      Map.merge(
        %{
          "id" => "sort",
          "name" => "Check the message",
          "group" => group,
          "type" => "ai.classify",
          "settings" => %{"prompt" => "{{input.text}}", "labels" => @labels}
        },
        more
      )

  @alert %{"from" => "Check", "to" => "Alert", "on" => "bad_words"}

  describe "a branch" do
    test "says each way, the one that ends too, and which way could be meant instead" do
      draft = %{
        "groups" => [group("Check"), group("Alert")],
        "steps" => [sort("Check"), wait("Tell me", "Alert")],
        "pipes" => [@alert]
      }

      assert [
               "Starts: " <> _webhook,
               "1. Check the message · " <> _,
               way,
               ends,
               "2. Tell me · " <> _
             ] =
               says(draft)

      assert way == "  If bad words: 2. Tell me"
      assert ends =~ "clean" and ends =~ "it is not sure" and ends =~ "the run ends there"

      assert %{"turn" => %{"step" => "sort", "to" => "clean"}, "part" => %{"pipe" => "p1"}} =
               Enum.at(story(draft), 2)
    end

    test "with both ways led on has nothing to turn" do
      draft = %{
        "groups" => [group("Check"), group("Alert"), group("Rest")],
        "steps" => [sort("Check"), wait("Tell me", "Alert"), wait("Keep it", "Rest")],
        "pipes" => [@alert, pipe("Check", "Rest", %{"on" => "clean"})]
      }

      assert Enum.filter(story(draft), & &1["turn"]) == []
      assert "  If clean: 3. Keep it" in says(draft)
    end

    test "by a condition can be turned on its pipe" do
      rule = %{"path" => "input.amount", "op" => "gt", "value" => "5000"}
      condition = %{"condition" => %{"rules" => [rule]}}

      draft = %{
        "groups" => [group("Check"), group("Alert")],
        "steps" => [wait("Wait", "Check"), wait("Ask", "Alert")],
        "pipes" => [pipe("Check", "Alert", condition)]
      }

      assert [%{"says" => says, "turn" => %{"pipe" => "p1"}}] =
               Enum.filter(story(draft), & &1["turn"])

      assert says =~ "5000" and says =~ "2. Ask"
    end
  end

  test "a plain pipe to the next step needs no words, and each step is told once" do
    draft = %{
      "groups" => [group("One"), group("Two"), group("Three")],
      "steps" => [wait("a", "One"), wait("b", "Two"), wait("c", "Three")],
      "pipes" => [pipe("One", "Two"), pipe("Two", "Three")]
    }

    assert ["Starts: " <> _, "1. a · " <> _, "2. b · " <> _, "3. c · " <> _] = says(draft)
  end

  test "a loop says where it goes back to" do
    back = %{"kind" => "loop", "max_visits" => 3, "on" => "ok"}

    draft = %{
      "groups" => [group("One"), group("Two")],
      "steps" => [wait("a", "One"), wait("b", "Two")],
      "pipes" => [pipe("One", "Two"), pipe("Two", "One", back)]
    }

    assert "  At most 3 runs: back to 1. a" in says(draft)
  end

  test "a group for each item and one at the same time hold their steps one step in" do
    draft = %{
      "groups" => [
        group("Mails", %{"mode" => "for_each", "rules" => %{"items" => "input.items"}}),
        group("Checks", %{"mode" => "together"})
      ],
      "steps" => [wait("a", "Mails"), wait("b", "Checks"), wait("c", "Checks")],
      "pipes" => [pipe("Mails", "Checks")]
    }

    assert [_start, "Mails, for each item:", "  1. a" <> _, "Checks, at the same time:" | rest] =
             says(draft)

    assert ["  2. b" <> _, "  3. c" <> _] = rest
  end

  test "each of two starts has its line and its steps" do
    draft = %{
      "triggers" => [
        %{"type" => "manual"},
        %{
          "type" => "schedule",
          "settings" => %{"cron" => "0 9 * * 1"},
          "group" => "Two",
          "id" => "t2"
        }
      ],
      "groups" => [group("One"), group("Two")],
      "steps" => [wait("a", "One"), wait("b", "Two")]
    }

    assert ["Starts: " <> _, "Starts: " <> _, "1. a" <> _, "2. b" <> _] = says(draft)
  end

  test "a start no pipe leaves begins at the first step, and what nothing leads to is left out" do
    draft = %{
      "groups" => [group("Start"), group("One"), group("Loose")],
      "steps" => [wait("a", "One"), wait("b", "Loose")]
    }

    assert ["Starts: " <> _, "1. a" <> _] = says(draft)
  end

  test "a long one ends with how many steps are left, and one with no step has no line" do
    steps = for n <- 1..15, do: wait("step #{n}", "One")
    lines = says(%{"groups" => [group("One")], "steps" => steps})
    assert length(lines) == Story.most()
    assert List.last(lines) == "and 5 more steps"

    assert says(%{"groups" => [group("One")]}) == []
  end

  test "its words carry no mark of a page, so a row and an agent read them as they are" do
    draft = %{
      "groups" => [group("Check"), group("Alert")],
      "steps" => [sort("Check"), wait("Tell me", "Alert")],
      "pipes" => [@alert]
    }

    refute Enum.any?(says(draft), &String.match?(&1, ~r/[\x{2066}-\x{2069}]/u))
  end
end
