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

  defp at(more \\ %{}),
    do: Map.merge(%{given: %{}, read: [@mark], steps: [], site_id: nil}, more)

  defp held(step, facts, at), do: step |> Floor.hold(facts, nil) |> Floor.held(at)

  defp get(url),
    do: %{"type" => "http", "settings" => %{"url" => url, "method" => "GET"}}

  defp input(words),
    do: %{"input" => words, "touched" => %{"input" => [@mark]}}

  test "any word holds a step that reaches outside, cannot be taken back or has a risk class" do
    step = %{"type" => "http", "settings" => %{}}

    for facts <- [facts(:outside), facts(:permanent), facts(:undoable, "money")],
        do: assert(held(step, facts, at()) == [@mark])

    for facts <- [facts(:none), facts(:undoable)],
        do: assert(held(step, facts, at()) == [])

    assert held(step, facts(:outside), at(%{vouched: [@mark]})) == []
  end

  test "words through a source the site trusts hold only what cannot be taken back or has a risk class" do
    step = %{"type" => "http", "settings" => %{}}
    trusted = Words.mark("webhook", nil, nil, "Shop")

    assert held(step, facts(:outside), at(%{read: [trusted]})) == []
    assert held(step, facts(:outside), at(%{read: [trusted, @other]})) == [@other]

    for facts <- [facts(:permanent), facts(:undoable, "money")],
        do: assert(held(step, facts, at(%{read: [trusted]})) == [trusted])

    at =
      at(%{
        given: %{"input" => %{"url" => "https://a.example"}, "touched" => %{"input" => [trusted]}}
      })

    assert held(get("{{input.url}}"), facts(:none), at) == []

    assert [%{tool: "*", risks: [:permanent]}] = Floor.rules(%{touched: [trusted]})
    assert [%{risks: [:outside, :permanent]}, _reads] = Floor.rules(%{touched: [trusted, @mark]})
    refute %{} |> Words.begun([trusted]) |> Visitor.asked?()
  end

  test "words that choose the host hold a step that only reads, and words after it do not" do
    at = at(%{given: input(%{"url" => "https://other.example/a", "id" => "7"})})

    assert held(get("{{input.url}}"), facts(:none), at) == [@mark]
    assert held(get("https://{{input.id}}.example.com/"), facts(:none), at) == [@mark]
    assert held(get("https://api.example/{{input.id}}?q={{input.url}}"), facts(:none), at) == []
    assert held(get("{{input.url}}"), facts(:none), Map.put(at, :vouched, [@mark])) == []
  end

  test "words that chose a host the author wrote elsewhere hold nothing once it is known" do
    at =
      at(%{
        given: input(%{"url" => "https://SHOP.example/a"}),
        steps: [get("https://shop.example/{{input.id}}")]
      })

    assert held(get("{{input.url}}"), facts(:none), at) == []
    assert held(get("{{input.url}}"), facts(:none), Map.put(at, :ahead, true)) == [@mark]

    for url <- [
          "https://shop.example.evil.example/",
          "https://shop.example@evil.example/",
          "shop"
        ],
        do:
          assert(
            held(get("{{input.url}}"), facts(:none), %{at | given: input(%{"url" => url})}) ==
              [@mark]
          )
  end

  test "a tool of an outside server that reads is held by what it is handed, one of the CMS is not" do
    at = at(%{given: input(%{"q" => "secret"})})
    use = &%{"type" => "cms.tool_call", "settings" => %{"tool" => &1, "args" => %{"q" => &2}}}

    assert held(use.("outside:web:fetch", "{{input.q}}"), facts(:none), at) == [@mark]
    assert held(use.("outside:web:fetch", "news"), facts(:none), at) == []
    assert held(use.("board.notices", "{{input.q}}"), facts(:none), at) == []
  end

  test "a held step asks where its level would let it run, unless a person saw the words" do
    for way <- [:alone, :covered] do
      assert Floor.way(way, [@mark], fn -> false end) == :ask
      assert Floor.way(way, [@mark], fn -> true end) == :covered
    end

    assert Floor.way(:ask, [@mark], fn -> true end) == :ask
    assert Floor.way(nil, [@mark], fn -> true end) == nil
    assert Floor.way(:alone, [], fn -> flunk("nothing to show") end) == :alone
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

    assert [any, outside] = Rules.of_caller(caller, nil) |> Enum.filter(&(&1.source == :outside))
    assert %{tool: "*", cap: :ask, risks: [:outside, :permanent]} = any
    assert %{tool: "outside:*", cap: :ask, risks: [:read]} = outside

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
