# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.PublishTest do
  @moduledoc """
  What the examples of a workflow say of a draft before it is published (#332), as pure answers: which
  steps count as changed, each gate at the sizes of the plan's table, the strongest answer first, and who
  may publish what.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Evals.{Gate, Publish}

  @write %{
    "id" => "write",
    "name" => "Write",
    "type" => "ai.generate",
    "settings" => %{"job" => "default", "prompt" => "A title"}
  }
  @wait %{"id" => "wait", "name" => "Wait", "type" => "delay", "settings" => %{"seconds" => 5}}

  defp definition(steps), do: %{"steps" => steps}

  defp ran(kept, more \\ %{}) do
    kept =
      Map.merge(
        %{
          "same" => 0,
          "better" => 0,
          "worse" => 0,
          "new" => 0,
          "compared" => 12,
          "asked" => 12,
          "must" => [],
          "must_count" => 0
        },
        kept
      )

    Map.merge(
      %{
        why: "publish",
        state: :apart,
        against_id: "live",
        cases: 12,
        unsteady: 0,
        no_result: 0,
        left_out: 0,
        report: %{"publish" => kept}
      },
      more
    )
  end

  defp said(gate, run), do: run |> gate.decide() |> elem(0)

  describe "changed/2" do
    test "a step whose model is sent something else is changed, a delay or a name is not" do
      live = definition([@write, @wait])
      assert Publish.changed(live, live) == []

      assert Publish.changed(
               definition([
                 %{@write | "name" => "Write it"},
                 put_in(@wait, ["settings", "seconds"], 9)
               ]),
               live
             ) == []

      assert [%{id: "write", name: "Write"}] =
               Publish.changed(
                 definition([put_in(@write, ["settings", "prompt"], "Short")]),
                 live
               )

      assert [%{id: "write"}] =
               Publish.changed(definition([put_in(@write, ["settings", "job"], "fast")]), live)
    end

    test "a new step and one that is gone are changed, and a first version changes them all" do
      second = %{@write | "id" => "sum", "name" => "Sum"}
      assert [%{id: "sum"}] = Publish.changed(definition([@write, second]), definition([@write]))
      assert [%{id: "sum"}] = Publish.changed(definition([@write]), definition([@write, second]))
      assert [%{id: "write"}] = Publish.changed(definition([@write, @wait]), nil)
      assert Publish.changed(definition([@wait]), nil) == []
    end
  end

  describe "the gates" do
    test "a must-pass example that fails stops at any size, and says which" do
      must = [%{"case_id" => "c", "name" => "A release note", "said" => "It has 71 letters."}]
      run = ran(%{"must" => must, "must_count" => 1, "compared" => 2})
      assert {:stop, said} = Gate.MustPass.decide(run)
      assert said =~ ~r/A release note.*71 letters.*must pass/
      assert said(Gate.MustPass, ran(%{})) == :open
    end

    test "a drop stops only when it is not luck, in ten examples or more" do
      for {worse, better, of, answer} <- [
            {6, 0, 12, :stop},
            {8, 1, 30, :stop},
            {10, 2, 30, :stop},
            {5, 0, 12, :open},
            {7, 1, 30, :open},
            {9, 2, 30, :open},
            {6, 0, 9, :open},
            {0, 6, 12, :open}
          ] do
        run = ran(%{"worse" => worse, "better" => better, "compared" => of})
        assert said(Gate.ProvenDrop, run) == answer, inspect({worse, better, of})
      end
    end

    test "what looks worse, or is unsteady, warns" do
      assert said(Gate.LooksWorse, ran(%{"worse" => 2, "better" => 1})) == :warn
      assert said(Gate.LooksWorse, ran(%{"worse" => 1, "better" => 1})) == :open
      assert {:warn, said} = Gate.LooksWorse.decide(ran(%{}, %{unsteady: 1}))
      assert said =~ "unsteady"
    end

    test "what could not tell is not checked, never open" do
      silent = "The provider did not answer within 30 seconds."
      unanswered = [%{"said" => "Other"}, %{"said" => silent}, %{"said" => silent}]

      assert {:not_checked, "3 of 12 examples gave no result. " <> ^silent} =
               Gate.Checked.decide(ran(%{"unanswered" => unanswered}, %{no_result: 3}))

      assert said(Gate.Checked, ran(%{}, %{left_out: 3})) == :not_checked
      assert {:not_checked, said} = Gate.Checked.decide(ran(%{"compared" => 5}))
      assert said =~ ~r/Only 5 .*6/

      few = ran(%{"compared" => 2}, %{cases: 2, passing: 2})

      assert {:not_checked, "All 2 of its examples pass, but it takes 6 " <> rest} =
               Gate.Checked.decide(few)

      assert rest =~ "Add 4 more examples."

      assert {:not_checked, "Its one example passes" <> rest} =
               Gate.Checked.decide(%{few | cases: 1, passing: 1})

      assert rest =~ "Add 5 more examples."

      assert {:not_checked, "Only 1 could be compared" <> rest} =
               Gate.Checked.decide(ran(%{"compared" => 1}, %{cases: 5, passing: 4}))

      assert rest =~ "Add one more example."

      assert said(Gate.Checked, ran(%{"compared" => 6})) == :open
      assert said(Gate.Checked, ran(%{"compared" => 0}, %{against_id: nil})) == :open
    end

    test "no gate of a publish speaks of another run" do
      for gate <- [Gate.MustPass, Gate.ProvenDrop, Gate.LooksWorse, Gate.Checked],
          do: assert(gate.decide(%{ran(%{}) | why: "night"}) == :not_mine)
    end
  end

  describe "verdict/2" do
    defp gates(said),
      do: Map.new(said, fn {key, said} -> {key, %{"said" => said, "why" => key}} end)

    test "the strongest answer is the one, with its reasons" do
      run = %{state: :apart, failure: nil, gates: gates(a: "warn", b: "stop", c: "not_checked")}
      assert Publish.verdict(run, %{stops: :publish}) == {:stop, [:b]}
      assert Publish.verdict(run, %{stops: :nothing}) == {:not_checked, [:c]}

      assert {:warn, [:a]} =
               Publish.verdict(%{run | gates: gates(a: "warn", b: "open")}, %{stops: :publish})
    end

    test "a run that ended early, or that no gate read, is not checked" do
      assert {:not_checked, ["No key."]} =
               Publish.verdict(%{state: :failed, failure: "No key.", gates: %{}}, %{
                 stops: :publish
               })

      assert {:not_checked, []} =
               Publish.verdict(%{state: :apart, failure: nil, gates: %{}}, %{stops: :publish})
    end
  end

  describe "refusal/3" do
    @editor %{
      master_user: false,
      site_id: "s",
      permissions: [%{name: "admin:dashboard:automation:workflow"}]
    }

    test "what is open or only warns goes on, and so does a draft with nothing to try" do
      for look <- [
            %{state: :nothing, said: :open, why: []},
            %{state: :no_example, said: :open, why: []},
            %{state: :tried, said: :warn, why: []}
          ],
          do: refute(Publish.refusal(look, %{}, @editor))
    end

    test "what was not checked asks first, and any publisher may say so" do
      look = %{state: :to_try, said: :not_checked, why: [], suite: %{stops: :publish}}
      assert Publish.refusal(look, %{}, @editor) =~ "without the check"
      refute Publish.refusal(look, %{unchecked: true}, @editor)
      assert Publish.refusal(%{look | state: :running}, %{}, @editor) =~ "being tried"
    end

    test "a suite that only warns holds nothing, whatever it could not check" do
      look = %{state: :to_try, said: :not_checked, why: ["Too few."], suite: %{stops: :nothing}}

      for state <- [:to_try, :waits, :running, :tried],
          do: refute(Publish.refusal(%{look | state: state}, %{}, @editor))
    end

    test "too few examples are not worth another try, and the refusal doesn't ask for one" do
      run = %{against_id: "before", cases: 1, inserted_at: DateTime.utc_now()}
      suite = %{stops: :publish, cases_count: 1, cases_changed_at: nil}
      look = %{state: :tried, said: :not_checked, why: ["Add 5."], suite: suite, run: run}

      refute Publish.again?(look)
      refute Publish.refusal(look, %{}, @editor) =~ "Try them again"

      enough = put_in(look.suite.cases_count, 6)
      assert Publish.again?(enough)
      assert Publish.refusal(enough, %{}, @editor) =~ "Try them again"
    end

    test "what is stopped takes a reason, of the site's owner or a master" do
      look = %{state: :tried, said: :stop, why: ["A title is too long."]}
      assert Publish.refusal(look, %{unchecked: true}, @editor) =~ "too long"
      assert Publish.refusal(look, %{anyway: "I know"}, @editor) =~ "owner or a master"
      owner = %{@editor | permissions: [%{name: "admin:dashboard:automation:*"}]}
      assert Publish.refusal(look, %{anyway: "  "}, owner) =~ "too long"
      refute Publish.refusal(look, %{anyway: "The rule is old"}, owner)
    end
  end
end
