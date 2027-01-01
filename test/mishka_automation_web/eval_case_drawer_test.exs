# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.EvalCaseDrawerTest do
  @moduledoc "What the drawer of a case shows of the last run in a suite of a part (#335): each try with its own answer."
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias MishkaAutomation.{EvalCase, EvalResult, EvalSuite}
  alias MishkaAutomationWeb.Evals.CaseDrawer
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Test.Text

  defp verdict(try, status, reason, must \\ true),
    do: %{
      "check" => "rule.holds",
      "check_version" => "1",
      "status" => status,
      "reason" => reason,
      "must" => must,
      "try" => try
    }

  defp drawer(result, said \\ %{}) do
    kase = %EvalCase{
      __metadata__: said,
      name: "A date nobody wrote is left empty",
      input: %{"start" => %{"text" => String.duplicate("Two lamps, please. ", 40) <> "The end."}},
      expect: [],
      origin: :plugin,
      inserted_at: DateTime.utc_now(),
      last_result: struct(EvalResult, result)
    }

    suite = said[:suite] || %EvalSuite{kind: :part, subject: "automation.steps"}

    (&CaseDrawer.case_drawer/1)
    |> render_component(suite: suite, kase: kase, may?: false, edits?: false, user: said[:user])
    |> LazyHTML.from_fragment()
  end

  defp texts(html, testid),
    do: for(one <- LazyHTML.query(html, "[data-testid=#{testid}]"), do: LazyHTML.text(one))

  test "an unsteady case shows each try apart, with what it answered, and all of the input" do
    answered = &%{"steps" => %{"read" => %{"name" => "Read", "output" => %{"ordered_on" => &1}}}}

    html =
      drawer(
        state: :unsteady,
        verdicts: [verdict(1, "fail", "ordered_on is 2024-01-01."), verdict(2, "pass", "Empty.")],
        tries: [
          %{"try" => 1, "status" => "fail", "outcome" => answered.("2024-01-01")},
          %{"try" => 2, "status" => "pass", "outcome" => answered.("")}
        ]
      )

    assert [first, second] = texts(html, "eval-case-try")
    assert first =~ "ordered_on is 2024-01-01."
    refute first =~ "Empty."
    assert second =~ "Empty."

    assert [one, other] = texts(html, "eval-case-answered")
    assert one =~ "2024-01-01"
    assert other =~ "Nothing to read."

    assert [_one, whole] = texts(html, "eval-case-got-whole")
    assert whole =~ ~s("ordered_on": "")

    assert [whole] = texts(html, "eval-case-input-whole")
    assert whole =~ "The end."
    assert texts(html, "eval-case-expected") == []
  end

  test "where it is asked is said only of an example that has a place" do
    asked_in = &(&1 |> texts("eval-case-input") |> hd() |> Text.unmarked() =~ "Asked in")
    refute asked_in.(drawer(%{state: :pass}))
    assert asked_in.(drawer(%{state: :pass}, %{place: "Site memory"}))
  end

  test "an answer that is no workflow's is shown as it is" do
    html =
      drawer(
        state: :fail,
        verdicts: [verdict(1, "fail", "It changed the draft.")],
        tries: [
          %{"try" => 1, "status" => "fail", "outcome" => %{"text" => "Done.", "changed" => 1}}
        ]
      )

    assert [got] = texts(html, "eval-case-got")
    assert got =~ "changed: 1"
    assert got =~ "text: Done."
    assert [whole] = texts(html, "eval-case-got-whole")
    assert whole =~ ~s("text": "Done.")
  end

  test "each step is read by its name and its fields, with the data of all of them folded" do
    steps = %{
      "a" => %{"name" => "Write", "output" => %{"text" => "Two mugs.\nBoth blue."}},
      "b" => %{"name" => "Tag", "output" => %{"tags" => ["new", "blue"], "title" => "Mugs"}}
    }

    html =
      drawer(
        state: :pass,
        verdicts: [verdict(1, "pass", "Two mugs.")],
        tries: [%{"try" => 1, "status" => "pass", "outcome" => %{"steps" => steps}}]
      )

    assert [write, tag] = texts(html, "eval-case-got")
    assert write =~ ~r/Write\s+Two mugs\.\nBoth blue\./
    refute write =~ "text:"
    assert tag =~ ~r/Tag\s+tags: new, blue\s*title: Mugs/
    assert Enum.empty?(LazyHTML.query(html, "[data-testid=eval-case-got-whole][open]"))
  end

  test "a failed case of a workflow leads to what could fix it, of its step when it asks one" do
    suite = %EvalSuite{kind: :workflow, subject: "workflow", workflow_id: "w1"}
    reader = %{site_id: "s1", permissions: [%{name: "admin:dashboard:automation:checks"}]}
    tries = &[%{"try" => 1, "status" => "fail", "outcome" => %{"steps" => &1}}]
    links = &(&1 |> LazyHTML.query("[data-testid^=eval-case-fix-]") |> LazyHTML.attribute("href"))

    failed = fn state, steps, user ->
      links.(
        drawer([state: state, verdicts: [], tries: tries.(steps)], %{suite: suite, user: user})
      )
    end

    assert [lessons, prompts, findings] = failed.(:fail, %{"write" => %{}}, reader)
    assert lessons =~ "step=w1%3Awrite"
    assert prompts == Routes.prompt_versions_path("w1", "write")
    assert findings == Routes.findings_path("w1")

    assert [lessons, ^findings] = failed.(:fail, %{"write" => %{}, "tag" => %{}}, reader)
    assert lessons =~ "workflow=w1"
    assert failed.(:pass, %{"write" => %{}}, reader) == []
    assert failed.(:fail, %{"write" => %{}}, %{site_id: "s1", permissions: []}) == []
  end

  test "a rule that may fail is told as optional, and one that decides is not" do
    said = fn others, status ->
      html =
        drawer(
          state: :pass,
          verdicts: [verdict(1, "fail", "It has no emoji.", false) | others],
          tries: [%{"try" => 1, "status" => status, "outcome" => nil}]
        )

      html |> texts("eval-case-said") |> hd()
    end

    other = verdict(1, "pass", "It holds a price.")

    assert said.([other], "pass") =~
             ~r/It has no emoji\.\s+This rule is optional, so it does not count\./

    refute said.([%{other | "must" => false}], "fail") =~ "optional"

    # A run kept from when it did count.
    assert said.([other], "fail") =~ "This rule is optional now. When this ran, it still counted."
  end
end
