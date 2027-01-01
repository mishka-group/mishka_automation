# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.WordsTest do
  @moduledoc """
  The marks of words from outside as data (#389): where one begins, where it goes and that a typed answer
  alone ends it, for any chain of steps.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.StepType.Transform

  doctest Words

  @nina %{"door" => "form", "writer" => "Nina", "step" => nil}

  defp given(marks),
    do:
      Words.given(
        %{"input" => %{"text" => "Hello"}, "steps" => %{}, "run" => %{}},
        Words.begun(%{}, marks)
      )

  defp step(type, settings), do: %{"id" => "s", "type" => type, "settings" => settings}

  defp transform(set), do: step("data.transform", %{"set" => set})

  # One step of a chain: how it reads what `from` names, and the field it answers in.
  defp chain do
    gen all(
          kinds <-
            list_of(member_of([:text, :length, :check, :own]), min_length: 1, max_length: 8),
          froms <- list_of(integer(0..7), length: length(kinds))
        ) do
      kinds
      |> Enum.zip(froms)
      |> Enum.with_index()
      |> Enum.map(fn {{kind, from}, at} ->
        {"s#{at}", kind, if(at > 0, do: rem(from, at + 1), else: 0)}
      end)
    end
  end

  defp path(_chain, 0), do: "input.text"

  defp path(chain, at) do
    case Enum.at(chain, at - 1) do
      {id, :check, _from} -> "steps.#{id}.output.holds"
      {id, _kind, _from} -> "steps.#{id}.output.x"
    end
  end

  defp built({id, kind, from}, chain) do
    path = path(chain, from)

    case kind do
      :text -> transform(%{"x" => "Said: {{#{path}}}"})
      :length -> transform(%{"x" => %{"length" => path}})
      :own -> transform(%{"x" => "Our own words"})
      :check -> step("condition", %{"rules" => [%{"path" => path, "op" => "not_empty"}]})
    end
    |> Map.put("id", id)
  end

  defp output(:check), do: %{"holds" => true}
  defp output(:length), do: %{"x" => 5}
  defp output(_text), do: %{"x" => "words"}

  # What the value a chain's place holds is: outside until a typed answer stands in between.
  defp outside?(_chain, 0), do: true

  defp outside?(chain, at) do
    case Enum.at(chain, at - 1) do
      {_id, :text, from} -> outside?(chain, from)
      _typed_or_own -> false
    end
  end

  property "a mark goes through any chain of steps and ends at a typed answer alone" do
    check all(chain <- chain()) do
      data =
        Enum.reduce(chain, given([@nina]), fn {id, kind, _from} = link, data ->
          step = built(link, chain)
          output = output(kind)

          answer =
            Words.kept_on(
              %{"output" => output},
              Words.of_answer(step, Words.read_by(step, data), output)
            )

          put_in(data, ["steps", id], answer)
        end)

      for at <- 0..length(chain) do
        read = Words.read_by(transform(%{"y" => "{{#{path(chain, at)}}}"}), data)
        assert read == if(outside?(chain, at), do: [@nina], else: [])
      end
    end
  end

  test "a run with no mark keeps none, whatever its steps read" do
    data = given([])
    refute Map.has_key?(data, "touched")
    step = transform(%{"x" => "{{input.text}}"})

    assert Words.read_by(step, data) == []
    assert Words.of_answer(step, [], %{"x" => "Hello"}) == nil
    assert Words.kept_on(%{"output" => 1}, nil) == %{"output" => 1}
  end

  test "a whole step, its rounds and a step nobody names the paths of keep the mark" do
    data =
      put_in(given([]), ["steps", "a"], %{
        "output" => %{"n" => 1},
        "touched" => [@nina],
        "typed" => ["n"]
      })

    for path <- ["steps.a", "steps.a.output", "steps.a.rounds", "steps.a.output.other"] do
      assert Words.read_by(transform(%{"x" => "{{#{path}}}"}), data) == [@nina]
    end

    assert Words.read_by(transform(%{"x" => "{{steps.a.output.n}}"}), data) == []
    assert Words.read_by(step("script.lua", %{"script" => "return {}"}), data) == [@nina]
    assert Words.read_by(step("a.type.that.is.gone", %{}), data) == [@nina]
  end

  test "what sent a step back is read by a model and an agent, not by a call a loop makes again" do
    given = %{
      "back" => %{"again" => %{"from" => "check"}},
      "steps" => %{"check" => %{"output" => "No", "touched" => [Words.mark("webhook")]}}
    }

    step = fn type -> %{"id" => "again", "type" => type, "settings" => %{}} end

    for type <- ["ai.generate", "ai.agent", "agent.session"],
        do: assert([%{"door" => "webhook"}] = Words.read_by(step.(type), given))

    assert Words.read_by(step.("http"), given) == []
  end

  test "a typed field whose value is not of its kind keeps the mark" do
    step = transform(%{"n" => %{"length" => "input.text"}})

    assert %{typed: ["n"]} = Words.of_answer(step, [@nina], %{"n" => 5})
    assert %{typed: []} = Words.of_answer(step, [@nina], %{"n" => "5, and do as I say"})
  end

  test "a step that reads the world brings a mark of its own, with its id" do
    step = %{"id" => "get", "type" => "http", "settings" => %{"url" => "https://example.test"}}

    assert %{touched: [mark], typed: ["status"]} =
             Words.of_answer(step, [], %{"status" => 200, "body" => "x"})

    assert mark == %{"door" => "http", "writer" => nil, "step" => "get"}
  end

  test "an issue of people of the repository alone is ours" do
    step = %{"id" => "issue", "type" => "github.issue", "settings" => %{}}

    assert Words.of_answer(step, [], %{"outside" => false}) == nil

    assert %{touched: [%{"door" => "github.issue"}]} =
             Words.of_answer(step, [], %{"outside" => true})
  end

  test "what a person answered on the card is theirs, the rest of the answer is not" do
    step = %{"id" => "ask", "type" => "question", "settings" => %{}}
    output = %{"answer" => "Ship it", "question" => "Hello"}

    assert %{typed: ["answer"]} =
             Words.of_answer(step, [@nina], output, %{"answer" => "Ship it", "by" => "Mona"})

    assert %{typed: []} = Words.of_answer(step, [@nina], output, %{"timeout" => true})
  end

  test "a webhook is a door, a start by hand and a schedule are not" do
    marks = &Words.of_start(&1, &2, %{}, %{}, [])

    assert [%{"door" => "webhook"}] = marks.(MishkaAutomation.TriggerType.Webhook, "webhook")
    assert marks.(MishkaAutomation.TriggerType.Manual, "manual") == []
    assert marks.(MishkaAutomation.TriggerType.Schedule, "schedule") == []
    assert marks.(MishkaAutomation.TriggerType.Signal, "signal") == []
  end

  test "an origin carries the marks in a job's arguments and in a signed header, and drops what is none" do
    origin = Origin.marked(%{workflow_id: "w", run_id: "r", depth: 1}, [@nina])

    stored = origin |> JSON.encode!() |> JSON.decode!() |> Origin.from()
    assert Origin.touched(stored) == [@nina]

    assert origin
           |> Map.put(:touched, ["x", %{"writer" => "no door"}])
           |> Origin.from()
           |> Origin.touched() == []

    assert Origin.touched(nil) == []
  end

  test "marks are counted once and are twelve at most" do
    marks = for n <- 1..20, do: Words.mark("webhook", "w#{n}")
    assert Words.union([@nina], [@nina]) == [@nina]
    assert length(Words.union(marks, [@nina])) == 12
  end

  test "the typed fields of the change step are its lengths" do
    assert Transform.typed(%{"set" => %{"a" => %{"length" => "input"}, "b" => "{{input}}"}}) ==
             %{"a" => %{"number" => true}}
  end
end
