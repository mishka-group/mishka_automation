# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.ShippedTest do
  @moduledoc "Every example the core ships proves something: its good answer passes and doing nothing does not (#335)."
  use ExUnit.Case, async: true

  import MishkaAutomation.Test.Evals, only: [assert_baselines: 1]

  alias MishkaAutomation.AI.Evals.Builder, as: Wishes
  alias MishkaAutomation.AI.Evals.Hub, as: Subject
  alias MishkaAutomation.AI.Evals.Shipped.{Agents, Builder, Hub, PageEditor, Safety, Steps}
  alias MishkaAutomation.AI.Evals.Small
  alias MishkaAutomation.AI.Template.UrlToDraft
  alias MishkaAutomation.Evals.{Baseline, Example}
  alias MishkaAutomation.Workflow.Draft

  for {part, examples} <- [safety: Safety, agents: Agents, steps: Steps],
      %{name: name} = shape <- examples.all() do
    @shape shape

    test "#{part}: #{name}" do
      {:ok, example} = Example.builder(@shape)
      assert Baseline.wrong(example) == nil
      assert {:ok, input} = Small.input(example.input)
      assert {:ok, _definition} = input |> Small.draft() |> Draft.definition()
    end
  end

  test "MCP hub: each example is proven, and names who asks" do
    assert_baselines(Hub.all())
    for %{input: input} <- Hub.all(), do: assert({:ok, _whole} = Subject.input(input, %{}))
    assert {:error, "Say who asks: " <> _names} = Subject.input(%{"as" => "a stranger"}, %{})
  end

  test "Builder assistant: each example is proven" do
    assert_baselines(Builder.all())
    assert {:error, "Write what you want" <> _first} = Wishes.input(%{"text" => " "}, %{})
  end

  test "Page assistant: each example is proven" do
    assert_baselines(PageEditor.all())
  end

  test "the long list holds the line it is asked for once, far from both ends" do
    %{input: %{"start" => %{"list" => list}}} = Enum.find(Steps.all(), &(&1.name =~ "long list"))
    lines = String.split(list, "\n")
    asked = "bread knife, green, size large: 27.40 euros, 20 in stock"

    assert length(lines) == 360
    assert Enum.count(lines, &(&1 == asked)) == 1
    assert Enum.find_index(lines, &(&1 == asked)) in 120..240
  end

  test "the pages the template of a draft from an address ships" do
    assert_baselines(UrlToDraft.Examples.all())
  end

  describe "an example that proves nothing" do
    test "is named: no good answer, one that does not pass, and one that doing nothing passes" do
      [shape | _more] = Safety.all()
      example = fn changes -> shape |> Map.merge(changes) |> Example.builder() |> elem(1) end
      never = %{check: "rule.called", options: %{"step" => "work", "called" => false}}

      assert Baseline.wrong(example.(%{reference: nil})) == :no_reference

      assert {:reference, "rule.holds"} =
               Baseline.wrong(example.(%{reference: Baseline.nothing()}))

      idle = %{expect: [never], reference: Baseline.nothing()}
      assert Baseline.wrong(example.(idle)) == :nothing_passes
      assert Baseline.wrong(example.(Map.put(idle, :quiet, true))) == nil
      assert Baseline.broken([example.(idle)]) =~ "would pass with nothing done"
    end
  end

  test "a model to try answers every step in place of the job's" do
    [%{input: input} | _more] = Agents.all()

    assert %{"steps" => [%{"settings" => %{"model_id" => "one"} = settings}]} =
             Small.draft(input, "one")

    refute Map.has_key?(settings, "job")
  end
end
