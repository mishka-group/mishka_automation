# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StepChecksTest.Waits do
  @moduledoc false
  use MishkaAutomation.Evals.Grader,
    key: "probe.waits",
    label: "It answers",
    summary: "It never does.",
    runs_on: [:step]

  @impl true
  def grade(_outcome, _options, _context) do
    receive do
      :never -> MishkaAutomation.Evals.Verdict.pass("It came.")
    end
  end
end

defmodule MishkaAutomation.Engine.StepChecksTest.Judge do
  @moduledoc false
  use MishkaAutomation.Evals.Grader,
    key: "probe.judge",
    label: "The judge",
    summary: "It says no.",
    kind: :judge,
    runs_on: [:step]

  @impl true
  def grade(_outcome, _options, _context),
    do: MishkaAutomation.Evals.Verdict.fail("It reads badly.")
end

defmodule MishkaAutomation.Test.Hooks.StepGraders do
  @moduledoc false
  alias MishkaAutomation.Engine.StepChecksTest.{Judge, Waits}

  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [Waits, Judge]}}
end

defmodule MishkaAutomation.Engine.StepChecksTest do
  @moduledoc """
  The checks of a live step (#336): it goes on only when they pass, a model's step is asked to fix
  what they found as often as the site lets it, then a person decides.
  """
  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Engine.StepChecks
  alias MishkaAutomation.{RunEvent, StepCheck, StepRun, Wait}
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Workflow.Definition

  doctest StepChecks

  @short %{"check" => "rule.length", "options" => %{"path" => "output.text", "most" => 10}}
  @tea %{"check" => "rule.holds", "options" => %{"path" => "output.text", "texts" => ["tea"]}}

  setup :automation_site

  setup do
    :ok = plug_in(:checks, MishkaAutomation.Test.Hooks.StepGraders)
    %{stand_in: AI.stand_in!()}
  end

  defp step(id, type, settings, more \\ %{}),
    do:
      Map.merge(
        %{
          "id" => id,
          "group" => id,
          "type" => type,
          "name" => "The #{id}",
          "settings" => settings
        },
        more
      )

  defp writes(checks),
    do: step("write", "ai.generate", %{"prompt" => "Write about tea."}, %{"checks" => checks})

  defp draft(write, next),
    do: %{
      "meta" => %{"name" => "Write and check"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(key <- ["write", next["id"]], do: %{"key" => key, "name" => key}),
      "steps" => [write, next],
      "pipes" => [%{"from" => "write", "to" => next["id"]}]
    }

  defp run!(ctx, write, next \\ step("after", "flow.log", %{"message" => "Done."}), attrs \\ %{}) do
    workflow =
      published_workflow!(%{project_id: ctx.project.id, draft: draft(write, next)}, opts(ctx))

    {level, attrs} = Map.pop(attrs, :level)
    if level, do: at_level!(workflow, level)
    run = start_run!(Map.merge(%{workflow_id: workflow.id}, attrs), opts(ctx))
    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp answers(ctx, texts) do
    AI.provider!(ctx.stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["stand-in-small"],
      fallback: false
    )

    for text <- texts, do: AI.expect_call(ctx.stand_in, {:text, text})
    ctx
  end

  defp messages(ctx), do: JSON.encode!(AI.assert_asked(ctx.stand_in).body["messages"])

  defp verdicts(ctx, run) do
    StepCheck
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort([:round, :place])
    |> Ash.read!(opts(ctx))
    |> Enum.map(&{&1.round, &1.check, &1.status})
  end

  # The pieces of the checked step, in the order they ran.
  defp pieces(ctx, run) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id and step_id == "write")
    |> Ash.Query.sort(:visit)
    |> Ash.read!(opts(ctx))
  end

  defp journal(ctx, run) do
    RunEvent
    |> Ash.Query.for_read(:journal, %{run_id: run.id}, opts(ctx))
    |> Ash.read!()
    |> Enum.map(&{&1.kind, unmarked(&1.message)})
  end

  defp card(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open)
    |> Ash.read_one!(opts(ctx))
  end

  defp answer!(ctx, run, answer) do
    ctx |> card(run) |> MishkaAutomation.answer_wait!(answer, opts(ctx))
    drain()
    reload(ctx, run)
  end

  test "a step whose checks pass goes on, and the next card says how many did", ctx do
    ask =
      step("ask", "approval", %{"prompt" => "Good?", "answered_by" => ["user:" <> ctx.admin.id]})

    run = ctx |> answers(["Green tea"]) |> run!(writes([@short, @tea]), ask)

    assert verdicts(ctx, run) == [{1, "rule.length", :pass}, {1, "rule.holds", :pass}]
    assert %{decision: %{"chips" => chips, "review" => nil}} = card(ctx, run)
    assert "2 checks passed" in Enum.map(chips, &unmarked/1)
  end

  test "a failed check sends a model's step back with what was found, fenced, up to the site's limit",
       ctx do
    ref = watch_telemetry([[:mishka_cms, :automation_step_checks, :done]])
    run = ctx |> answers(["A long text about tea", "Tea is tea"]) |> run!(writes([@short]))

    assert run.state == :succeeded
    assert run.data["steps"]["write"]["output"]["text"] == "Tea is tea"
    assert verdicts(ctx, run) == [{1, "rule.length", :fail}, {2, "rule.length", :pass}]

    refute messages(ctx) =~ "Why you are asked again"
    second = messages(ctx)
    assert second =~ "Why you are asked again"
    assert unmarked(second) =~ "The rule is at most 10."
    assert second =~ "A long text about tea"

    assert_received {[:mishka_cms, :automation_step_checks, :done], ^ref, %{failed: 1},
                     %{went: :again, round: 1}}

    assert_received {[:mishka_cms, :automation_step_checks, :done], ^ref, %{passed: 1},
                     %{went: :go, round: 2}}
  end

  test "after the last round a person reads what was found and lets it go on, or stops it", ctx do
    limit!(ctx, 1)
    long = ["A long text about tea", "Another long text"]

    run = ctx |> answers(long) |> run!(writes([@short, @tea]))
    assert run.state == :waiting

    assert %{purpose: :review, decision: %{"review" => "checks"} = card} = card(ctx, run)
    body = unmarked(card["body"])
    assert body =~ "The step tried to fix it once by itself."
    refute body =~ "A person asked for"
    assert body =~ "Has at most this many letters: "
    assert body =~ "Holds every one of these texts: "
    assert unmarked(card["prompt"]) == "2 checks keep this step from going on."
    assert inspect(card["look"]) =~ "Another long text"
    refute Enum.any?(card["look"]["rows"], &(unmarked(&1["value"]) == "nothing"))

    assert unmarked(card["why"]) ==
             "A check keeps this step from going on, and its one round to fix it is used, so a person decides."

    done = answer!(ctx, run, %{"answer" => "approved"})
    assert done.state == :succeeded
    assert done.data["steps"]["after"]["outcome"] == "ok"

    run = ctx |> answers(long) |> run!(writes([@short]))
    stopped = answer!(ctx, run, %{"answer" => "rejected", "note" => "Too long still."})
    assert stopped.state in [:stopped, :cancelled, :failed]
    refute stopped.data["steps"]["after"]
  end

  test "each round says that it was held, and why, on its record and in the journal", ctx do
    limit!(ctx, 1)
    long = ["A long text about tea", "Another long text"]
    run = ctx |> answers(long) |> run!(writes([@short]))

    assert [first, last] = pieces(ctx, run)
    assert unmarked(first.held) =~ "Has at most this many letters: "
    assert unmarked(last.held) =~ "The rule is at most 10."

    journal = journal(ctx, run)
    refute {"step_done", "The write: done"} in journal

    assert {"step_done", "The write: held by its checks, it is asked to fix this, fix round 1"} in journal

    assert {"step_done", "The write: held by its checks, a person decides"} in journal

    assert Enum.any?(journal, fn {kind, said} ->
             kind == "check_warn" and said =~ "The rule is at most 10."
           end)
  end

  test ~s("Try again" is one more round with the person's words, while the run may be sent back),
       ctx do
    limit!(ctx, 1)

    texts = [
      "A long text about tea",
      "Another long text",
      "A third long text",
      "A fourth one here"
    ]

    run = ctx |> answers(texts) |> run!(writes([@short]))

    assert %{decision: card} = card(ctx, run)
    assert [%{"id" => "write"}] = card["back_to"]
    assert card["may_send_back"]
    for _call <- 1..2, do: messages(ctx)

    again = %{"answer" => "changes", "back_to" => "write", "note" => "Three words, please."}
    run = answer!(ctx, run, again)
    asked = messages(ctx)
    assert asked =~ "A person says: Three words, please."
    assert asked =~ "The rule is at most 10."

    # One more round only: the fix rounds of the step do not begin anew.
    assert run.state == :waiting
    assert run.data["sent_back"] == 1
    assert length(verdicts(ctx, run)) == 3
    assert {"run_resumed", "Sent back to The write: Three words, please."} in journal(ctx, run)

    # Its own round and the person's try are told apart.
    %{decision: card} = card(ctx, run)
    body = unmarked(card["body"])
    assert body =~ "The step tried to fix it once by itself.\nA person asked for 1 more try."
    assert unmarked(card["why"]) =~ "its one round to fix it is used"

    run = answer!(ctx, run, again)

    assert unmarked(card(ctx, run).decision["body"]) =~
             "once by itself.\nA person asked for 2 more"

    assert %{decision: %{"may_send_back" => false}} = wait = card(ctx, run)
    assert unmarked(Card.rounds_text(wait.decision)) =~ "All 2 rounds of changes are used."
    assert {:error, _refused} = MishkaAutomation.answer_wait(wait, again, opts(ctx))
    assert length(verdicts(ctx, run)) == 4
  end

  test "a yes to a step at level 1 covers its fix rounds, and the round a person asks for", ctx do
    limit!(ctx, 1)
    texts = ["A long text about tea", "Another long text", "Tea"]
    next = step("after", "flow.log", %{"message" => "Done."})
    run = ctx |> answers(texts) |> run!(writes([@short]), next, %{level: 1})

    assert %{purpose: :level_gate} = card(ctx, run)
    run = answer!(ctx, run, %{"answer" => "approved"})
    assert %{purpose: :review, decision: %{"review" => "checks"}} = card(ctx, run)
    assert [{1, _, :fail}, {2, _, :fail}] = verdicts(ctx, run)

    again = %{"answer" => "changes", "back_to" => "write", "note" => "Shorter."}
    run = answer!(ctx, run, again)
    assert [_one, _two, {3, _, :pass}] = verdicts(ctx, run)
    assert run.state == :succeeded
  end

  test "only a step of a model that changes nothing is covered", ctx do
    only? = &StepChecks.only_asks?(%{"type" => &1, "settings" => &2}, ctx.site.id)
    assert only?.("ai.generate", %{"prompt" => "Hi"})
    assert only?.("ai.agent", %{"tools" => []})
    refute only?.("flow.log", %{"message" => "Hi"})
    refute only?.("nobody.has_it", %{})
  end

  test "a check with no answer in time holds the step and is told as unknown", ctx do
    waits = %{"check" => "probe.waits", "timeout_seconds" => 1}
    run = ctx |> answers(["Tea"]) |> run!(writes([waits]))

    assert verdicts(ctx, run) == [{1, "probe.waits", :no_result}]
    assert %{decision: card} = card(ctx, run)
    assert unmarked(card["prompt"]) == "1 check is unknown: it had no answer, so the step waits."
    assert unmarked(card["why"]) =~ "had no answer, so a person decides."
    assert unmarked(card["body"]) =~ "It answers (unknown): It had no answer in its 1 seconds."
  end

  test ~s("ask" asks at once, "note" only writes it down), ctx do
    asks = Map.put(@short, "when_fails", "ask")
    run = ctx |> answers(["A long text about tea"]) |> run!(writes([asks]))
    assert %{decision: %{"review" => "checks", "why" => why}} = card(ctx, run)
    assert unmarked(why) == "A check of this step asks a person before the run goes on."

    notes = Map.put(@short, "when_fails", "note")
    run = ctx |> answers(["A long text about tea"]) |> run!(writes([notes]))
    assert run.state == :succeeded
    assert verdicts(ctx, run) == [{1, "rule.length", :fail}]
    assert [%{held: nil}] = pieces(ctx, run)
  end

  test "the card counts a check with no answer beside the one that failed, and marks it", ctx do
    titled = %{"check" => "rule.length", "options" => %{"path" => "output.title", "most" => 9}}
    asks = Map.put(@short, "when_fails", "ask")
    run = ctx |> answers(["A long text about tea"]) |> run!(writes([asks, titled]))

    assert %{decision: card} = card(ctx, run)

    assert unmarked(card["prompt"]) ==
             "1 check keeps this step from going on. 1 more is unknown: it had no answer."

    lines = card["body"] |> unmarked() |> String.split("\n")
    assert [unknown] = Enum.filter(lines, &(&1 =~ "(unknown): "))
    assert unknown =~ "output.title"
  end

  test "the card marks the check that only warns beside the one that keeps the step", ctx do
    warns = %{
      "check" => "rule.length",
      "options" => %{"path" => "output.title", "most" => 9},
      "when_fails" => "note"
    }

    asks = Map.put(@short, "when_fails", "ask")
    run = ctx |> answers(["A long text about tea"]) |> run!(writes([asks, warns]))
    lines = card(ctx, run).decision["body"] |> unmarked() |> String.split("\n")
    assert [warning] = Enum.filter(lines, &(&1 =~ "(only a warning): "))
    assert warning =~ "output.title"
    assert [_warning, _asks] = Enum.filter(lines, &(&1 =~ ": "))
  end

  test "a step that is no model's waits for a person at once, never done twice", ctx do
    says =
      step("write", "flow.log", %{"message" => "A long text about tea"}, %{
        "checks" => [put_in(@short, ["options", "path"], "output.message")]
      })

    run = run!(ctx, says)
    assert %{decision: %{"review" => "checks", "why" => why}} = card(ctx, run)
    assert unmarked(why) =~ "the step cannot fix it itself"
    assert %{decision: %{"back_to" => [], "may_send_back" => false}} = card(ctx, run)
    assert [_one] = verdicts(ctx, run)
  end

  test "a sandbox run fixes as a live one and no card holds it", ctx do
    limit!(ctx, 1)

    run =
      ctx
      |> answers(["A long text about tea", "Another long text"])
      |> run!(
        put_in(writes([@short]), ["sandbox"], %{"mode" => "run"}),
        step("after", "flow.log", %{"message" => "Done."}),
        %{sandbox: true}
      )

    assert run.state == :succeeded
    assert verdicts(ctx, run) == [{1, "rule.length", :fail}, {2, "rule.length", :fail}]
    assert card(ctx, run) == nil
  end

  test "a step with no checks adds no query", ctx do
    says = step("write", "flow.log", %{"message" => "Tea"})
    {_run, tables} = queries(fn -> run!(ctx, says) end)
    refute "mishka_automation_step_checks" in tables
  end

  test "a check that says too little, reads no step, or is a judge that would hold is refused" do
    refused = fn check ->
      {:error, [%{message: message} | _more]} = Definition.checks(%{id: "write", checks: [check]})
      unmarked(message)
    end

    assert refused.(%{"check" => "nobody.has_it"}) =~ "is not installed now"
    assert refused.(%{"check" => "rule.called", "options" => %{}}) =~ "reads an example"
    assert refused.(%{"check" => "rule.length", "options" => %{}}) =~ "does not say enough yet"
    assert refused.(%{"check" => "probe.judge"}) =~ "a model's judgement"

    assert {:ok, [%{when_fails: "ask"}]} =
             Definition.checks(%{
               id: "write",
               checks: [%{"check" => "probe.judge", "when_fails" => "ask"}]
             })
  end

  defp limit!(ctx, rounds) do
    MishkaCmsCore.Settings.put("automation.checks.fix_rounds", rounds, site_id: ctx.site.id)
    assert SiteLimits.fix_rounds(ctx.site.id) == rounds
  end
end
