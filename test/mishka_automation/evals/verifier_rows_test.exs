# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.VerifierRowsTest do
  @moduledoc "The verifiers a person picks for a case are the checks it keeps, and come back as the same rows."
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Evals.Page.VerifierRows

  @text "steps.write.output.text"

  defp links(options, must \\ true),
    do: %{"check" => "text.links", "options" => options, "must" => must}

  defp refused(rows) do
    {:error, why} = VerifierRows.expect(rows, [])
    unmarked(why)
  end

  test "only a verifier that reads a value of an example is offered" do
    offered = Enum.map(VerifierRows.offered(), &elem(&1, 1))
    assert "text.links" in offered
    assert Enum.filter(offered, &(&1 in ~w(cms.receipt text.spelling judge.written))) == []
    refute VerifierRows.ours?(%{"check" => "of.no.plugin"})
  end

  test "a row is a check and back, and what else its settings held stays" do
    before = [links(%{"path" => @text, "most" => 5}, false), %{"check" => "rule.holds"}]
    rows = VerifierRows.rows(before)
    assert rows == [%{"check" => "text.links", "path" => @text, "soft" => true}]
    assert VerifierRows.expect(rows, before) == {:ok, [hd(before)]}

    title = %{"check" => "text.links", "path" => "steps.write.output.title"}

    assert VerifierRows.expect([title, title], before) ==
             {:ok, [links(%{"path" => "steps.write.output.title"})]}
  end

  test "a row that says too little is refused by its number" do
    whole = %{"check" => "text.links", "path" => @text}
    assert refused([]) == "Pick a verifier and what it looks at."
    assert refused([whole, %{"check" => "text.links"}]) == "Verifier 2: say what it looks at."
    assert refused([%{whole | "check" => "rule.holds"}]) == "Verifier 1: pick a verifier."
  end
end
