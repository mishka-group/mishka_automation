# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.FloorTest do
  @moduledoc "What marked words take away, rule by rule (`MishkaAutomation.Guard.Floor`, #390), with no run."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Guard.{Floor, Visitor, Words}
  alias MishkaAutomation.Hub.{Caller, Rules}

  doctest Floor

  @mark Words.mark("webhook")
  @other Words.mark("http", nil, "page")

  defp facts(effect, class \\ nil),
    do: %{effect: effect, risk_class: class, human?: false, reads_only?: effect == :none}

  defp way(way, facts, marks, shown? \\ false), do: Floor.way(way, facts, marks, fn -> shown? end)

  test "only a step that reaches outside, cannot be taken back or has a risk class is held" do
    for facts <- [facts(:outside), facts(:permanent), facts(:undoable, "money")] do
      assert way(:alone, facts, [@mark]) == :ask
      assert way(:covered, facts, [@mark]) == :ask
      assert way(:alone, facts, [@mark], true) == :covered
    end

    for facts <- [facts(:none), facts(:undoable)],
        do: assert(way(:alone, facts, [@mark]) == :alone)
  end

  test "it makes nothing looser, and a step without marks is not looked at" do
    assert way(:ask, facts(:outside), [@mark], true) == :ask
    assert way(nil, facts(:outside), [@mark], true) == nil

    assert Floor.way(:alone, facts(:outside), [], fn -> flunk("nothing to show") end) == :alone
  end

  test "a card showed a value only when it reads that path itself, as it is now" do
    human = %{"settings" => %{"prompt" => "{{input.text}}", "look_at" => "steps.write.output.x"}}

    assert Floor.shown?(human, [], ["input.text"])
    refute Floor.shown?(human, [], ["input.text", "input.name"])
    refute Floor.shown?(human, [], :all)

    refute Floor.shown?(%{"settings" => %{"prompt" => "{{steps.a.output.x}}"}}, ["a"], [
             "steps.a.output.x"
           ])
  end

  test "a yes that vouches takes the marks its card named, until words come anew" do
    data = Floor.vouched(%{}, %{"answer" => "approved", "vouched" => [@mark, @other]})
    assert Floor.unread([@mark, @other], data["vouched"]) == []
    assert Floor.vouched(%{}, %{"answer" => "rejected", "vouched" => [@mark]}) == %{}
    assert Floor.vouched(%{}, %{"answer" => "approved"}) == %{}

    again = Floor.brought(data, [@other])
    assert Floor.unread([@mark, @other], again["vouched"]) == [@other]
  end

  test "so many marks that some may be left out are never vouched for" do
    marks =
      for n <- 1..20,
          reduce: [],
          do: (marks -> Words.union(marks, [Words.mark("http", nil, "s#{n}")]))

    assert Floor.unread(marks, marks) == marks
  end

  test "a call of a run with such words asks where its level would let it run, and the rule is the hub's own" do
    {:ok, caller} =
      Caller.builder(%{site_id: Ash.UUID.generate(), group: "all", origin: %{touched: [@mark]}})

    assert [rule] = Rules.of_caller(caller, nil) |> Enum.filter(&(&1.source == :outside))
    assert %{tool: "*", cap: :ask, risks: [:outside, :permanent]} = rule

    for origin <- [nil, %{}, %{touched: []}, %{touched: [@mark], vouched: [@mark]}],
        do: assert(Floor.rules(origin) == [])
  end

  test "a run is asked for by somebody outside when its input has a mark" do
    assert Visitor.asked?(%{data: Words.begun(%{}, [@mark])})
    refute Visitor.asked?(%{data: %{"steps" => %{"a" => %{"touched" => [@mark]}}}})
    refute Visitor.asked?(%{data: nil})
  end

  test "what a chat asked a workflow or a bot for reads for whoever wrote it, and nothing else does" do
    run = fn kind, marks -> %{started_by_kind: kind, data: Words.begun(%{}, marks)} end
    chat = Words.mark("chat", "Lena")

    for kind <- [:chat, :bot] do
      refute Visitor.asked?(run.(kind, [chat]))
      refute Visitor.asked?(run.(kind, [chat, Words.mark("ai.agent", nil, "answer")]))
      assert Visitor.asked?(run.(kind, [chat, @mark]))
    end

    assert Visitor.asked?(run.(:workflow, [chat]))
  end

  test "such a run reads what its extension opened to anyone, and is offered what asks a person first" do
    assert Visitor.may?(%{risk: :read, open_to: :anyone})
    refute Visitor.may?(%{risk: :read, open_to: :staff})
    refute Visitor.may?(%{risk: :read, open_to: :members})
    assert Visitor.may?(%{risk: :outside, open_to: :staff})
    assert Visitor.may?(%{risk: :read, open_to: :staff, server_id: Ash.UUID.generate()})
  end
end
