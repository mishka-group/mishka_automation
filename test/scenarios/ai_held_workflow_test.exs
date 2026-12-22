# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AIHeldWorkflowTest do
  @moduledoc """
  Runs whose model call a budget has no room for (#287), in workflows the real engine runs against
  the stand-in provider (`MishkaAutomation.Test.AI`):

    * a run stopped at its third step waits there and goes on from it once the budget is raised, or
      after the site's midnight, and no step runs twice;
    * many held runs against a small new cap: the oldest go, the others keep waiting, and the cap is
      never passed, even when more are woken than fit;
    * a node that stops between the wake and the call: the next one makes the call, once;
    * what a step paid for before it was held is kept, and every billed call has a usage row;
    * the card that asks for a higher cap: a yes lets the run go on, a no leaves it waiting;
    * a sandbox run, which a person is watching, fails at once.

  Every call may cost $1: at most 100 tokens out at $10,000 a million. The engine's jobs are drained
  in the test (`MishkaAutomation.Test.Engine.drain/1`).
  """
  # The step types and the stand-in's provider are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  require Ash.Query

  alias MishkaAutomation.{Budget, Run, RunEvent, Scope, Usage, Wait}
  alias MishkaAutomation.Resources.Actions.ReleaseBudgetHeld
  alias MishkaAutomation.Test.AI

  @labels [
    %{"key" => "refund", "means" => "The customer wants their money back."},
    %{"key" => "question", "means" => "The customer asks something else."}
  ]

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      fallback: ctx[:fallback] == true,
      prices: %{"stand-in-small" => {"0", "10000"}, "stand-in-large" => {"0", "10000"}}
    )

    %{stand_in: stand_in}
  end

  defp step(id, type, settings),
    do: %{"id" => id, "type" => type, "name" => id, "settings" => settings}

  defp log(id), do: step(id, "flow.log", %{"message" => "#{id} ran"})

  defp write(id \\ "draft"),
    do: step(id, "ai.generate", %{"prompt" => "Reply kindly.", "max_tokens" => 100})

  defp workflow!(ctx, steps) do
    draft = %{
      "meta" => %{"name" => "Support desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "desk", "name" => "Desk"}],
      "steps" => Enum.map(steps, &Map.put(&1, "group", "desk"))
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp run!(ctx, workflow, attrs \\ %{}) do
    run = start_run!(Map.merge(%{workflow_id: workflow.id}, attrs), opts(ctx))
    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)

  defp states(ctx, runs), do: Enum.map(runs, &reload(ctx, &1).state)

  defp raise!(ctx, budget, cap),
    do:
      Budget
      |> Ash.get!(budget.id, opts(ctx))
      |> Ash.Changeset.for_update(:change, %{cap: cap}, opts(ctx))
      |> Ash.update!()

  defp held(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp release!(wait, site_id),
    do:
      wait
      |> Ash.Changeset.for_update(:release, %{}, tenant: site_id, authorize?: false)
      |> Ash.update!()

  defp keys(ctx, run) do
    Usage
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.map(& &1.key)
  end

  defp lines(ctx, run) do
    RunEvent
    |> Ash.Query.for_read(:journal, %{run_id: run.id}, opts(ctx))
    |> Ash.read!()
    |> Enum.map(&unmarked(&1.message))
  end

  # An answer that costs its worst, $1.
  defp billed(text), do: {:text, text, usage: %{in: 10, out: 100}}

  defp pass, do: ReleaseBudgetHeld.run(%{}, [], %{})

  test "an answer from notes held at its second call goes on from it, and its first is not asked again",
       ctx do
    budget = budget!(ctx.site, cap: 10)
    usage!(ctx.site, cost: "8.50")

    answer =
      step("answer", "ai.answer", %{
        "question" => "{{input.question}}",
        "sources" => "{{input.hits}}",
        "max_tokens" => 100
      })

    said = &billed(JSON.encode!(&1))
    AI.expect_call(ctx.stand_in, said.(%{"text" => "Thirty days."}))

    run =
      run!(ctx, workflow!(ctx, [answer]), %{
        input: %{
          "question" => "How long do I have?",
          "hits" => [%{"title" => "Refunds", "passage" => "Thirty days.", "note_id" => "n"}]
        }
      })

    assert run.state == :waiting
    AI.assert_asked(ctx.stand_in)

    AI.expect_call(
      ctx.stand_in,
      said.(%{
        "answered" => true,
        "sentences" => [%{"text" => "You have thirty days.", "sources" => [1]}]
      })
    )

    raise!(ctx, budget, 20)
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["answer"]["output"]["answer"] == "You have thirty days [1]."
    assert %{"messages" => [_asked, _first, _again]} = AI.assert_asked(ctx.stand_in).body
    assert length(Enum.uniq(keys(ctx, run))) == 2
  end

  test "a run held at its third step goes on from it once the budget is raised, no step twice",
       ctx do
    budget = budget!(ctx.site, cap: 10)
    usage!(ctx.site, cost: "9.50")
    workflow = workflow!(ctx, [log("first"), log("second"), write(), log("last")])
    run = run!(ctx, workflow)

    assert run.state == :waiting
    assert run.current_step_id == "draft"
    assert [%{purpose: :budget, held_by_id: held_by, until: nil}] = held(ctx, run)
    assert held_by == budget.id
    refute_received {:ai_stand_in, _port, _seen}

    AI.expect_call(ctx.stand_in, billed("Hello."))
    raise!(ctx, budget, 20)
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["draft"]["output"]["text"] == "Hello."

    # The woken step keeps its own row beside the one that waited, at the same visit and attempt.
    assert Enum.map(step_runs(run, opts(ctx)), &{&1.step_id, &1.visit, &1.attempt}) ==
             [
               {"first", 1, 1},
               {"second", 1, 1},
               {"draft", 1, 1},
               {"draft", 1, 1},
               {"last", 1, 1}
             ]

    for id <- ["first", "second", "last"],
        do: assert(Enum.count(lines(ctx, run), &(&1 =~ "#{id} ran")) == 1)

    AI.assert_asked(ctx.stand_in)
    refute_received {:ai_stand_in, _port, _again}
  end

  test "a run held by the day's budget goes on after the site's midnight", ctx do
    zone!(ctx, "Etc/GMT+12")
    budget!(ctx.site, period: :day, cap: 2)
    usage!(ctx.site, cost: "1.50")
    run = run!(ctx, workflow!(ctx, [write()]))
    assert run.state == :waiting
    pass()
    drain()
    assert reload(ctx, run).state == :waiting

    AI.expect_call(ctx.stand_in, billed("Good morning."))
    # Its day is another one there, always ahead: the clock is not moved.
    zone!(ctx, "Pacific/Kiritimati")
    pass()
    drain()
    assert reload(ctx, run).state == :succeeded
  end

  defp zone!(ctx, zone),
    do: MishkaCmsCore.Settings.put("automation.triggers.timezone", zone, site_id: ctx.site.id)

  describe "many held runs" do
    setup ctx do
      budget = budget!(ctx.site, cap: 10)
      usage!(ctx.site, cost: "9.50")
      workflow = workflow!(ctx, [write()])
      # Started before the first one is held: no run starts on a held budget.
      runs = for _run <- 1..5, do: start_run!(%{workflow_id: workflow.id}, opts(ctx))
      drain()
      assert Enum.all?(states(ctx, runs), &(&1 == :waiting))
      %{budget: budget, runs: runs}
    end

    test "a small new cap lets the oldest go and the others keep waiting", ctx do
      for _call <- 1..5, do: AI.expect_call(ctx.stand_in, billed("Hello."))
      raise!(ctx, ctx.budget, 12)
      drain()

      assert states(ctx, ctx.runs) ==
               [:succeeded, :succeeded, :waiting, :waiting, :waiting]

      assert_spent(ctx.site, :site, :month, "11.50")

      pass()
      drain()
      assert Enum.count(states(ctx, ctx.runs), &(&1 == :succeeded)) == 2

      raise!(ctx, ctx.budget, 16)
      drain()
      assert Enum.all?(states(ctx, ctx.runs), &(&1 == :succeeded))
      assert_spent(ctx.site, :site, :month, "14.50")
    end

    test "deleting the budget lets them all go", ctx do
      for _call <- 1..5, do: AI.expect_call(ctx.stand_in, billed("Hello."))
      :ok = Scope.destroy(ctx.budget, :remove, ctx.admin)
      drain()
      assert Enum.all?(states(ctx, ctx.runs), &(&1 == :succeeded))
    end

    test "more woken than fit: the cap is not passed, and the others wait at their place again",
         ctx do
      for _call <- 1..5, do: AI.expect_call(ctx.stand_in, billed("Hello."))

      ctx.budget
      |> Ash.Changeset.for_update(:change, %{cap: 12}, opts(ctx))
      |> Ash.update!()

      for run <- ctx.runs, [wait] = held(ctx, run), do: release!(wait, ctx.site.id)
      drain()

      states = states(ctx, ctx.runs)
      assert Enum.frequencies(states) == %{succeeded: 2, waiting: 3}
      assert_spent(ctx.site, :site, :month, "11.50")

      raise!(ctx, ctx.budget, 16)
      drain()
      assert Enum.all?(states(ctx, ctx.runs), &(&1 == :succeeded))

      for run <- ctx.runs,
          do: assert(Enum.all?(step_runs(run, opts(ctx)), &({&1.visit, &1.attempt} == {1, 1})))
    end
  end

  describe "the card that asks for a higher cap" do
    setup ctx do
      budget!(ctx.site, cap: 10, at_limit: :ask)
      usage!(ctx.site, cost: "9.50")
      run = run!(ctx, workflow!(ctx, [write()]))
      assert run.state == :waiting

      [card] =
        Wait
        |> Ash.Query.filter(purpose == :cap and state == :open)
        |> Ash.read!(action: :engine_read, tenant: ctx.site.id, authorize?: false)

      assert unmarked(card.decision["body"]) =~ "Runs stopped midway wait and keep their place."
      %{run: run, card: card}
    end

    defp answer!(ctx, answer) do
      {:ok, _card} = Scope.update(ctx.card, :answer, %{answer: answer}, ctx.admin)
      drain()
      pass()
      drain()
      reload(ctx, ctx.run)
    end

    test "a yes lets the held run go on", ctx do
      AI.expect_call(ctx.stand_in, billed("Hello."))
      assert answer!(ctx, %{"answer" => %{"cap" => 12}}).state == :succeeded
    end

    test "a no leaves it waiting", ctx do
      no = %{"answer" => "rejected", "reason_kind" => "not_now", "note" => "Next month."}
      assert answer!(ctx, no).state == :waiting
    end
  end

  test "a node that stops between the wake and the call: the next one calls, once", ctx do
    budget = budget!(ctx.site, cap: 10)
    usage!(ctx.site, cost: "9.50")
    run = run!(ctx, workflow!(ctx, [log("first"), write()]))
    [wait] = held(ctx, run)

    # Woken, its job not run yet: what a node that stops leaves behind.
    raise!(ctx, budget, 20)
    release!(wait, ctx.site.id)
    AI.expect_call(ctx.stand_in, billed("Hello."))
    crash_after_step(reload(ctx, run), ctx.admin)
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    AI.assert_asked(ctx.stand_in)
    refute_received {:ai_stand_in, _port, _again}
    assert [_one] = keys(ctx, run)
    assert held(ctx, run) == []
  end

  test "a step held at its second ask keeps its first answer, which is billed once", ctx do
    budget = budget!(ctx.site, cap: 10)
    usage!(ctx.site, cost: "8.50")

    sort =
      step("sort", "ai.classify", %{
        "prompt" => "Money back, please.",
        "labels" => @labels,
        "max_tokens" => 100
      })

    miss = %{"label" => "angry", "why" => "?", "confidence" => 5}
    AI.expect_call(ctx.stand_in, miss |> JSON.encode!() |> billed())
    run = run!(ctx, workflow!(ctx, [sort]))
    assert run.state == :waiting
    AI.assert_asked(ctx.stand_in)

    AI.expect_call(
      ctx.stand_in,
      {:object, %{"label" => "refund", "why" => "Money back.", "confidence" => 90}}
    )

    raise!(ctx, budget, 20)
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["sort"]["outcome"] == "refund"
    %{body: second} = AI.assert_asked(ctx.stand_in)
    assert length(second["messages"]) == 3
    refute_received {:ai_stand_in, _port, _third}
    assert length(keys(ctx, run)) == 2
  end

  # A refusal of the stand-in costs $0.05: 5 tokens out.
  @tag :fallback
  test "a refused first model is billed each time it is asked, the hold between them", ctx do
    budget = budget!(ctx.site, cap: 10, at_limit: :hold)
    usage!(ctx.site, cost: "9.00")
    AI.expect_call(ctx.stand_in, :refusal)
    run = run!(ctx, workflow!(ctx, [write()]))
    assert run.state == :waiting
    assert [_refused] = keys(ctx, run)

    AI.expect_call(ctx.stand_in, :refusal)
    AI.expect_call(ctx.stand_in, billed("Hello."))
    raise!(ctx, budget, 20)
    drain()

    assert reload(ctx, run).state == :succeeded
    keys = keys(ctx, run)
    assert [_, _, _] = keys
    assert keys == Enum.uniq(keys)
    assert_spent(ctx.site, :site, :month, "10.10")
  end

  test "a slow-down after the wake waits too, for the time its provider asked", ctx do
    budget = budget!(ctx.site, cap: 10)
    usage!(ctx.site, cost: "9.50")
    run = run!(ctx, workflow!(ctx, [write()]))
    AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})
    AI.expect_call(ctx.stand_in, billed("Hello."))
    raise!(ctx, budget, 20)
    drain()
    assert reload(ctx, run).state == :waiting
    assert [%{purpose: purpose, until: %DateTime{}}] = held(ctx, run)
    refute purpose == :budget

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_waits SET until = now() WHERE run_id = $1",
      [Ecto.UUID.dump!(run.id)]
    )

    drain(scheduled: true)
    assert reload(ctx, run).state == :succeeded
  end

  test "a sandbox run fails at once with why, and waits for nothing", ctx do
    budget!(ctx.site, cap: 10)
    usage!(ctx.site, cost: "9.50")
    real = Map.put(write(), "sandbox", %{"mode" => "run"})
    run = run!(ctx, workflow!(ctx, [real]), %{sandbox: true})

    assert run.state == :failed
    assert held(ctx, run) == []
    assert Enum.any?(lines(ctx, run), &(&1 =~ "Held: the site's budget of the month is spent."))
  end
end
