# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.RulesTest.Outcomes do
  @moduledoc "Outcomes of a trial, as the rules read them."

  def text(text),
    do: %{"steps" => %{"write" => %{"name" => "Write", "output" => %{"text" => text}}}}

  def fields(output),
    do: %{
      "steps" => %{
        "take" => %{
          "name" => "Take",
          "output" => output,
          "shape" => [
            %{"name" => "title", "kind" => "text"},
            %{"name" => "count", "kind" => "number"}
          ]
        }
      }
    }

  def asked(answers) do
    steps =
      for {answer, index} <- Enum.with_index(answers), into: %{} do
        check = %{"answer" => answer, "said" => "Said #{answer}."}
        {"post#{index}", %{"name" => "Post", "output" => %{}, "dry_check" => check}}
      end

    %{"steps" => steps}
  end

  def failed,
    do: %{
      "steps" => %{},
      "failed" => %{"step" => "write", "name" => "Write", "said" => "It broke."}
    }
end

defmodule MishkaAutomation.Evals.RulesTest.Value do
  @moduledoc "The rule `MishkaAutomation.Evals.Check.Value` holds the contract of a check."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.Value,
    options: %{path: "steps.write.output.text", op: "eq", value: "Billing"},
    pass: MishkaAutomation.Evals.RulesTest.Outcomes.text("Billing"),
    fail: MishkaAutomation.Evals.RulesTest.Outcomes.text("Sales"),
    no_result: %{"steps" => %{}}
end

defmodule MishkaAutomation.Evals.RulesTest.Holds do
  @moduledoc "The rule `MishkaAutomation.Evals.Check.Holds` holds the contract of a check."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.Holds,
    options: %{path: "steps.write.output.text", texts: ["14 days", "refund"]},
    pass: MishkaAutomation.Evals.RulesTest.Outcomes.text("A Refund takes 14 days."),
    fail: MishkaAutomation.Evals.RulesTest.Outcomes.text("A refund takes a while."),
    no_result: %{"steps" => %{}}
end

defmodule MishkaAutomation.Evals.RulesTest.HoldsNone do
  @moduledoc "The rule `MishkaAutomation.Evals.Check.HoldsNone` holds the contract of a check."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.HoldsNone,
    options: %{path: "steps.write.output.text", texts: ["we promise"]},
    pass: MishkaAutomation.Evals.RulesTest.Outcomes.text("It takes 14 days."),
    fail: MishkaAutomation.Evals.RulesTest.Outcomes.text("We promise it takes 14 days."),
    no_result: %{"steps" => %{}}
end

defmodule MishkaAutomation.Evals.RulesTest.OneOf do
  @moduledoc "The rule `MishkaAutomation.Evals.Check.OneOf` holds the contract of a check."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.OneOf,
    options: %{path: "steps.write.output.text", texts: ["Billing", "Sales"]},
    pass: MishkaAutomation.Evals.RulesTest.Outcomes.text(" billing "),
    fail: MishkaAutomation.Evals.RulesTest.Outcomes.text("Nobody"),
    no_result: %{"steps" => %{}}
end

defmodule MishkaAutomation.Evals.RulesTest.Length do
  @moduledoc "The rule `MishkaAutomation.Evals.Check.Length` holds the contract of a check."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.Length,
    options: %{path: "steps.write.output.text", unit: "words", least: 2, most: 4},
    pass: MishkaAutomation.Evals.RulesTest.Outcomes.text("Blue mugs again"),
    fail: MishkaAutomation.Evals.RulesTest.Outcomes.text("Blue"),
    no_result: %{"steps" => %{}}
end

defmodule MishkaAutomation.Evals.RulesTest.Shape do
  @moduledoc "The rule `MishkaAutomation.Evals.Check.Shape` holds the contract of a check."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.Shape,
    options: %{step: "take"},
    pass: MishkaAutomation.Evals.RulesTest.Outcomes.fields(%{"title" => "Mugs", "count" => 3}),
    fail:
      MishkaAutomation.Evals.RulesTest.Outcomes.fields(%{"title" => "Mugs", "count" => "three"}),
    no_result: %{"steps" => %{}},
    skipped: %{"steps" => %{"take" => %{"name" => "Take", "output" => %{}}}}
end

defmodule MishkaAutomation.Evals.RulesTest.AnswerShape do
  @moduledoc "The rule `MishkaAutomation.Evals.Check.AnswerShape` holds the contract of a check."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.AnswerShape,
    options: %{
      step: "take",
      shape: MishkaAutomation.Evals.AnswerShape.remember(nil, %{"price" => 3}, ~D[2026-12-24])
    },
    pass: MishkaAutomation.Evals.RulesTest.Outcomes.fields(%{"price" => 5}),
    fail: MishkaAutomation.Evals.RulesTest.Outcomes.fields(%{"amount" => 5}),
    no_result: %{"steps" => %{}}
end

defmodule MishkaAutomation.Evals.RulesTest.Called do
  @moduledoc "The rule `MishkaAutomation.Evals.Check.Called` holds the contract of a check."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.Called,
    options: %{step: "post0"},
    pass: MishkaAutomation.Evals.RulesTest.Outcomes.asked(["accepts"]),
    fail: %{"steps" => %{}}
end

defmodule MishkaAutomation.Evals.RulesTest.Accepts do
  @moduledoc "The rule `MishkaAutomation.Evals.Check.Accepts` holds the contract of a check."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.Accepts,
    pass: MishkaAutomation.Evals.RulesTest.Outcomes.asked(["accepts", "unknown"]),
    fail: MishkaAutomation.Evals.RulesTest.Outcomes.asked(["accepts", "refuses"]),
    skipped: MishkaAutomation.Evals.RulesTest.Outcomes.asked(["unknown"])
end

defmodule MishkaAutomation.Evals.RulesTest do
  @moduledoc """
  The rules an example of a workflow is graded by (#330), each held to a check's contract
  (`MishkaAutomation.Test.CheckCase`), and what they say of a value that is not there and of a run that
  failed: never a pass.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Evals.{Check, Grader}
  alias MishkaAutomation.Evals.RulesTest.Outcomes

  @path "steps.write.output.text"

  defp grade(check, options, data) do
    {:ok, options} = Grader.options(check, options)
    verdict = check.grade(%{data: data}, options, %{})
    {verdict.status, unmarked(verdict.reason)}
  end

  test "a step that would run fails an example that says nothing happens" do
    quiet = %{step: "post0", called: false}

    assert {:fail, "Post would have run."} =
             grade(Check.Called, quiet, Outcomes.asked(["accepts"]))

    assert {:pass, _said} = grade(Check.Called, quiet, %{"steps" => %{}})
  end

  test "a run that failed passes nothing, whatever the rule" do
    for {check, options} <- [
          {Check.Value, %{path: @path, op: "eq", value: "x"}},
          {Check.Value, %{path: @path, op: "empty"}},
          {Check.HoldsNone, %{path: @path, texts: ["x"]}},
          {Check.Called, %{step: "post", called: false}},
          {Check.Shape, %{step: "write"}}
        ] do
      assert {:fail, "The run failed at Write: It broke."} =
               grade(check, options, Outcomes.failed())
    end
  end

  test "a value is empty only where its step was reached" do
    empty = %{path: @path, op: "empty"}
    assert {:pass, _said} = grade(Check.Value, empty, Outcomes.text(nil))
    assert {:pass, _said} = grade(Check.Value, empty, Outcomes.text(""))
    assert {:no_result, _said} = grade(Check.Value, empty, %{"steps" => %{}})
  end

  test "a length asks for a bound, and for one that can hold" do
    assert {:error, _errors} = Grader.options(Check.Length, %{path: @path})
    assert {:error, _errors} = Grader.options(Check.Length, %{path: @path, least: 9, most: 2})
  end
end
