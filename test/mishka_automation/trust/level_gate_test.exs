# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.SureSteps do
  @moduledoc false
  # A confidence source: a step named "Do sure" is sure; it tells the test what it was handed.
  def call(%{step: %{"name" => "Do sure"}} = data) do
    send(:persistent_term.get({__MODULE__, :test}), {:asked_sure, Map.delete(data, :step)})
    {:reply, %{data | sure: true}}
  end

  def call(data), do: {:reply, data}
end

defmodule MishkaAutomation.Trust.LevelGateTest do
  # The engine runs: its Jido processes share the sandbox.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Test.Work
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Wait

  @checked [:mishka_cms, :automation_level_gate, :checked]

  setup :automation_site

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()
    :ok
  end

  defp work(id, fields \\ %{}),
    do:
      Map.merge(
        %{
          "id" => id,
          "type" => "test.work",
          "name" => "Do " <> id,
          "retry" => %{"max_attempts" => 1}
        },
        fields
      )

  defp approval(id),
    do: %{
      "id" => id,
      "type" => "approval",
      "name" => "Approve " <> id,
      "settings" => %{"prompt" => "Go on?", "answered_by" => ["role:publisher"]}
    }

  defp run!(ctx, steps, level, input \\ %{}) do
    paths =
      steps
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [from, to] -> %{"from" => from["id"], "to" => to["id"]} end)

    draft = %{
      "meta" => %{"name" => "Gate"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => paths
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx, ctx.admin))
      |> at_level!(level)

    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx, ctx.admin))
    drain()
    run!(ctx, run)
  end

  defp run!(ctx, %{id: id}), do: MishkaAutomation.get_run!(id, opts(ctx, ctx.admin))

  defp cards(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp rows(ctx, run), do: step_runs(run, tenant: ctx.site.id, authorize?: false)

  defp calls(run),
    do: Work.effects() |> Enum.filter(fn {key, _n} -> String.starts_with?(key, run.id) end)

  defp answer!(ctx, card, answer) do
    {:ok, _answered} = MishkaAutomation.answer_wait(card, answer, opts(ctx, ctx.admin))
    drain()
  end

  describe "the rules" do
    test "each kind waits, runs or waits if unsure by level, and a risk class waits at every level" do
      assert Gate.cells("read") == [:wait, :run, :run, :after]
      assert Gate.cells("undo") == [:wait, :run, :run, :after]
      assert Gate.cells("outside") == [:wait, :wait, :unsure, :after]
      assert Gate.cells("permanent") == [:wait, :wait, :unsure, :after]
      assert Gate.cells("risk") == [:wait, :wait, :wait, :wait]

      outside = Gate.of(%{"type" => "http", "settings" => %{"method" => "POST"}}, nil)
      payment = Gate.of(%{"type" => "http", "risk_class" => "payments"}, nil)
      steering = Gate.of(%{"type" => "condition"}, nil)

      assert Enum.map(1..4, &Gate.decide(&1, outside, false)) == [:ask, :ask, :ask, :alone]
      assert Gate.decide(3, outside, false, fn -> true end) == :alone

      assert Gate.decide(3, outside, true, fn -> flunk("a covered step asks no source") end) ==
               :covered

      assert Gate.decide(2, outside, false, fn -> flunk("only an unsure cell asks") end) == :ask
      assert Enum.map(1..4, &Gate.decide(&1, payment, false)) == [:ask, :ask, :ask, :ask]
      assert Gate.decide(4, payment, true) == :covered
      assert Enum.map(1..4, &Gate.decide(&1, steering, false)) == [nil, nil, nil, nil]
    end
  end

  describe "level 3 holds what it is unsure of" do
    test "an outside step at level 3 waits for a person when no confidence source is plugged in",
         ctx do
      ref = watch_telemetry([@checked])
      run = run!(ctx, [work("send", %{"effect" => "outside"})], 3)

      assert run.state == :waiting
      assert calls(run) == []
      assert_received {@checked, ^ref, _m, %{way: :ask, kind: "outside", level: 3}}
      assert [%{purpose: :level_gate}] = cards(ctx, run)
    end

    test "a confidence source that says a step is sure lets it run alone, and only that step",
         ctx do
      :persistent_term.put({MishkaAutomation.Test.Hooks.SureSteps, :test}, self())

      :ok =
        plug_in(MishkaAutomation.Events.step_confidence(), MishkaAutomation.Test.Hooks.SureSteps)

      run = run!(ctx, [work("sure", %{"effect" => "outside"})], 3)

      assert run.state == :succeeded
      assert [{_key, 1}] = calls(run)
      assert cards(ctx, run) == []
      site_id = ctx.site.id
      run_id = run.id

      assert_received {:asked_sure,
                       %{level: 3, site_id: ^site_id, run_id: ^run_id, sure: false, facts: facts}}

      assert facts.effect == :outside

      other = run!(ctx, [work("send", %{"effect" => "permanent"})], 3)
      assert other.state == :waiting
      assert calls(other) == []
    end
  end

  describe "the engine" do
    test "an outside step at level 2 waits on its own card and runs once a person lets it", ctx do
      ref = watch_telemetry([@checked])
      run = run!(ctx, [work("send", %{"effect" => "outside"})], 2)

      assert run.state == :waiting
      assert calls(run) == []
      assert_received {@checked, ^ref, _measurements, %{way: :ask, kind: "outside"}}

      assert [card] = cards(ctx, run)

      assert {card.purpose, card.card_class, card.decision["level_gate"]} ==
               {:level_gate, "out", true}

      assert [%{"id" => "send", "effect" => "outside"}] = card.decision["next"]
      refute card.decision["may_send_back"]
      assert [%{level_gate: :asked, state: :waiting, risk_kind: "outside"}] = rows(ctx, run)

      answer!(ctx, card, %{"answer" => "approved"})

      run = run!(ctx, run)
      assert run.state == :succeeded
      assert [{_key, 1}] = calls(run)
      assert [%{level_gate: :asked, state: :succeeded}] = rows(ctx, run)
      assert [_one] = cards(ctx, run)
    end

    test "a step a person does not let run never runs, and the run stops with why", ctx do
      run = run!(ctx, [work("send", %{"effect" => "outside"})], 2)
      [card] = cards(ctx, run)

      answer!(ctx, card, %{
        "answer" => "rejected",
        "note" => "Not this week.",
        "reason_kind" => "not_now"
      })

      run = run!(ctx, run)
      assert run.state == :cancelled
      assert run.error =~ "Not this week"
      assert calls(run) == []
      assert [%{state: :failed, level_gate: :refused}] = rows(ctx, run)
    end

    test "the same step runs alone at level 4, and a change it can undo runs alone at level 2",
         ctx do
      ref = watch_telemetry([@checked])
      outside = run!(ctx, [work("send", %{"effect" => "outside"})], 4)
      undo = run!(ctx, [work("save")], 2)

      assert {outside.state, undo.state} == {:succeeded, :succeeded}
      assert cards(ctx, outside) ++ cards(ctx, undo) == []
      assert [%{level_gate: :alone, risk_kind: "outside"}] = rows(ctx, outside)
      assert [%{level_gate: :alone, risk_kind: "undo"}] = rows(ctx, undo)
      assert_received {@checked, ^ref, _m, %{way: :alone, kind: "outside", level: 4}}
    end

    test "at level 1 every step that acts waits, and a step that only steers never does", ctx do
      run = run!(ctx, [work("save")], 1)

      assert run.state == :waiting
      assert [%{purpose: :level_gate}] = cards(ctx, run)
    end

    test "a person's approval on the way covers the steps after it: one card, not two", ctx do
      run = run!(ctx, [approval("ok"), work("send", %{"effect" => "outside"})], 2)
      [card] = cards(ctx, run)
      assert card.purpose == :step

      answer!(ctx, card, %{"answer" => "approved"})

      run = run!(ctx, run)
      assert run.state == :succeeded
      assert [_one] = cards(ctx, run)
      {asks, sends} = ctx |> rows(run) |> Enum.split_with(&(&1.step_id == "ok"))
      assert Enum.all?(asks, &is_nil(&1.level_gate))
      assert [%{level_gate: :covered, risk_kind: "outside"}] = sends
    end

    test "a step of a risk class asks at level 4, and its card is a Risky action", ctx do
      run = run!(ctx, [work("refund", %{"risk_class" => "payments"})], 4)

      assert run.state == :waiting
      assert [card] = cards(ctx, run)

      assert {card.card_class, card.risk_class, card.decision["risk_class"]} ==
               {"risk", "payments", "payments"}

      assert [%{level_gate: :asked, risk_class: "payments"}] = rows(ctx, run)
    end

    test "a step a person let run is not asked again for its next attempt", ctx do
      retried = %{
        "effect" => "outside",
        "retry" => %{"max_attempts" => 2, "backoff_seconds" => 1}
      }

      run = run!(ctx, [work("send", retried)], 2, %{"fail_once" => ["send"]})
      [card] = cards(ctx, run)

      answer!(ctx, card, %{"answer" => "approved"})
      run = run!(ctx, run)
      assert run.state == :waiting

      [retry] =
        Wait
        |> Ash.Query.filter(run_id == ^run.id and purpose == :retry and state == :open)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      {:ok, _expired} =
        retry
        |> Ash.Changeset.for_update(:expire, %{}, engine(ctx))
        |> Ash.update()

      drain()

      run = run!(ctx, run)
      assert run.state == :succeeded
      assert [_one] = cards(ctx, run)

      assert [%{attempt: 1, level_gate: :asked}, %{attempt: 2, level_gate: :asked}] =
               rows(ctx, run)
    end

    test "a sandbox run is never held: its outside step is only written down", ctx do
      draft = %{
        "meta" => %{"name" => "Sandbox"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => [Map.put(work("send", %{"effect" => "outside"}), "group", "g")]
      }

      workflow =
        published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx, ctx.admin))

      run =
        start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx, ctx.admin))

      drain()

      assert run!(ctx, run).state == :succeeded
      assert cards(ctx, run) == []
      assert [%{level_gate: nil, recorded: true}] = rows(ctx, run)
    end
  end

  describe "a level that moves while a run goes" do
    # Sets the workflow's level as the gate is asked about the step `at`, before its next steps.
    defp moves!(ctx, at, level) do
      handler = "moves-#{inspect(self())}"
      on_exit(fn -> :telemetry.detach(handler) end)

      :telemetry.attach(handler, @checked, &__MODULE__.move/4, {ctx.site.id, at, level})
    end

    @doc false
    def move(_event, _measurements, %{step_id: at} = meta, {site_id, at, level}) do
      %{workflow: workflow} =
        MishkaAutomation.Run
        |> Ash.get!(meta.run_id, tenant: site_id, authorize?: false)
        |> Ash.load!(:workflow, tenant: site_id, authorize?: false)

      at_level!(workflow, level)
    end

    def move(_event, _measurements, _meta, _moved), do: :ok

    defp outside(id), do: work(id, %{"effect" => "outside"})

    test "lowered, its next step that acts waits for a person, and the run keeps its first level",
         ctx do
      ref = watch_telemetry([@checked])
      moves!(ctx, "one", 2)
      run = run!(ctx, [outside("one"), outside("two")], 4)

      assert {run.state, run.level_at_start} == {:waiting, 4}
      assert_received {@checked, ^ref, _m, %{step_id: "one", way: :alone, level: 4}}
      assert_received {@checked, ^ref, _m, %{step_id: "two", way: :ask, level: 2}}
      assert [{one, 1}] = calls(run)
      assert one =~ ":one:"

      assert [%{purpose: :level_gate} = card] = cards(ctx, run)
      assert unmarked(card.decision["why"]) =~ "level 2"

      answer!(ctx, card, %{"answer" => "approved"})
      assert run!(ctx, run).state == :succeeded
      assert length(calls(run)) == 2
    end

    test "raised, nothing changes for it: its next step still waits", ctx do
      ref = watch_telemetry([@checked])
      moves!(ctx, "one", 4)
      run = run!(ctx, [work("one"), outside("two")], 2)

      assert run.state == :waiting
      assert_received {@checked, ^ref, _m, %{step_id: "one", way: :alone, level: 2}}
      assert_received {@checked, ^ref, _m, %{step_id: "two", way: :ask, level: 2}}
    end

    test "a step a person let run stays let, though the level went down while its card waited",
         ctx do
      run = run!(ctx, [outside("one")], 2)
      [card] = cards(ctx, run)
      run |> Ash.load!(:workflow, opts(ctx, ctx.admin)) |> Map.fetch!(:workflow) |> at_level!(1)

      answer!(ctx, card, %{"answer" => "approved"})
      assert run!(ctx, run).state == :succeeded
      assert [_one] = cards(ctx, run)
    end

    test "the level is read once before a step that would run alone, and never before one that asks",
         ctx do
      repo = AshPostgres.DataLayer.Info.repo(MishkaAutomation.Workflow, :mutate)
      ref = watch_telemetry([repo.config()[:telemetry_prefix] ++ [:query]])

      assert run!(ctx, [work("one"), work("two")], 2).state == :succeeded
      assert length(level_reads(ref)) == 2

      assert run!(ctx, [work("one")], 1).state == :waiting
      assert run!(ctx, [outside("one")], 2).state == :waiting
      assert level_reads(ref) == []
    end

    # The reads that select a workflow's level and little more.
    defp level_reads(ref, found \\ []) do
      receive do
        {_event, ^ref, _times, %{source: "mishka_automation_workflows", query: query}} ->
          if query =~ ~r/^SELECT \S+"id", \S+"level" FROM/,
            do: level_reads(ref, [query | found]),
            else: level_reads(ref, found)

        {_event, ^ref, _times, _other} ->
          level_reads(ref, found)
      after
        0 -> found
      end
    end
  end

  describe "the blocklist" do
    test "a step of a blocked type never runs at any level, and the run stops with the rule's why",
         ctx do
      {:ok, _rule} =
        MishkaAutomation.block_step("test.*", "Test work is done by a person.", opts(ctx))

      ref = watch_telemetry([@checked])
      run = run!(ctx, [work("save")], 4)

      assert run.state == :cancelled
      assert run.error =~ "Test work is done by a person"
      assert calls(run) == []
      assert cards(ctx, run) == []

      assert [%{state: :failed, level_gate: :blocked, blocked_by: "test.*"}] = rows(ctx, run)
      assert_received {@checked, ^ref, _m, %{way: :blocked, step_id: "save"}}
    end

    test "a rule added while the level's card waits counts the approved step it refuses", ctx do
      run = run!(ctx, [work("send", %{"effect" => "outside"})], 2)
      assert [%{level_gate: :asked}] = rows(ctx, run)
      [card] = cards(ctx, run)

      {:ok, rule} = MishkaAutomation.block_step("test.work", "Never here.", opts(ctx))
      answer!(ctx, card, %{"answer" => "approved"})

      assert run!(ctx, run).state == :cancelled
      assert calls(run) == []
      assert [%{state: :failed, level_gate: :blocked, blocked_by: "test.work"}] = rows(ctx, run)

      assert [{title, _run}] = MishkaAutomationWeb.Trust.Rules.last_hits(rule)
      assert unmarked(title) =~ ~s("Do send")
    end

    test "a person's approval does not lift it, and a step it does not name runs", ctx do
      {:ok, _rule} = MishkaAutomation.block_step("test.work", "Never here.", opts(ctx))

      run = run!(ctx, [approval("ok"), work("save")], 2)
      [card] = cards(ctx, run)
      answer!(ctx, card, %{"answer" => "approved"})

      assert run!(ctx, run).state == :cancelled
      assert calls(run) == []

      other =
        run!(
          ctx,
          [
            %{
              "id" => "pause",
              "type" => "delay",
              "name" => "Pause",
              "settings" => %{"seconds" => 1}
            }
          ],
          2
        )

      refute other.state in [:cancelled, :failed]
    end

    test "another site's rule is not this site's, and a sandbox run is never refused", ctx do
      other = automation_site(%{})

      {:ok, _rule} =
        MishkaAutomation.block_step("test.work", "Not on the other site.", opts(other))

      assert run!(ctx, [work("save")], 2).state == :succeeded

      {:ok, _rule} = MishkaAutomation.block_step("test.work", "Not here either.", opts(ctx))

      draft = %{
        "meta" => %{"name" => "Sandbox"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => [Map.put(work("save"), "group", "g")]
      }

      workflow =
        published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx, ctx.admin))

      run = start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx, ctx.admin))
      drain()

      assert run!(ctx, run).state == :succeeded
      assert [%{level_gate: nil, recorded: true}] = rows(ctx, run)
    end
  end

  defp engine(ctx),
    do: [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}, authorize?: false]
end
