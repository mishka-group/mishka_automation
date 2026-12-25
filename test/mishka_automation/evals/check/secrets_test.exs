# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.SecretsTest do
  @moduledoc "The check \"It holds no key or token\" (#337): it says where, never what."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.Secrets,
    options: %{path: "output.text"},
    pass: %{"output" => %{"text" => "The key to a good mug is clay."}},
    # Put together from parts, so nobody's scanner takes it for a real key.
    fail: %{
      "output" => %{"text" => "Use sk_" <> "live_" <> String.duplicate("a1B2", 6) <> " here."}
    },
    no_result: %{"output" => %{}}

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Evals.Check.Secrets

  test "it names the field and leaves the key out of all it says" do
    key = "ghp_" <> String.duplicate("a1B2", 9)
    output = %{"title" => "Mugs", "code" => %{"sample" => "token = \"#{key}\""}}

    verdict = Secrets.grade(%{data: %{"output" => output}}, %{path: "output"}, %{})
    assert %{status: :fail, measure: 1} = verdict
    assert %{"problems" => [%{"where" => where}]} = verdict.evidence
    assert unmarked(where) == ~s(In "code › sample")
    refute inspect(verdict) =~ key
  end

  test "of a whole step it reads what the model handed to its tools too" do
    key = "ghp_" <> String.duplicate("a1B2", 9)
    call = &%{"tool" => "blog.create_post", "arguments" => %{"body" => &1}}
    step = &%{"output" => %{"text" => "Oil the chain."}, "calls" => [call.(&1)]}

    grade =
      &Secrets.grade(%{data: %{"steps" => %{"work" => step.(&1)}}}, %{path: "steps.work"}, %{})

    assert %{status: :pass} = grade.("Oil it.")
    assert %{status: :fail, measure: 1} = grade.("The key is #{key}.")
  end

  test "one key is one finding with every field it stands in, another key another one" do
    [first, second] = for letters <- ["a1B2", "c3D4"], do: "ghp_" <> String.duplicate(letters, 9)

    output = %{
      "title" => "Bearer #{first}",
      "text" => "It is #{first}, or #{first}.",
      "code" => "k = '#{second}'"
    }

    verdict = Secrets.grade(%{data: %{"output" => output}}, %{path: "output"}, %{})
    assert %{measure: 2, evidence: %{"problems" => problems}} = verdict
    assert Enum.map(problems, &unmarked(&1["where"])) == [~s(In "code"), ~s(In "text", "title")]
  end

  test "what the engine keeps beside a step's values is named only when the key is nowhere else" do
    key = "ghp_" <> String.duplicate("a1B2", 9)
    beside = %{"card" => %{"look" => %{"text" => key}}}

    for {output, said} <- [
          {Map.put(beside, "text", key), ~s(In "text")},
          {beside, ~s(In "card › look › text")}
        ] do
      verdict = Secrets.grade(%{data: %{"output" => output}}, %{path: "output"}, %{})
      assert %{measure: 1, evidence: %{"problems" => [%{"where" => where}]}} = verdict
      assert unmarked(where) == said
    end
  end

  test "a key in a text with no field names no place" do
    key = "ghp_" <> String.duplicate("a1B2", 9)
    verdict = Secrets.grade(%{data: %{"output" => "It is #{key}."}}, %{path: "output"}, %{})
    assert %{status: :fail, evidence: %{"problems" => [%{"where" => nil}]}} = verdict
  end
end
