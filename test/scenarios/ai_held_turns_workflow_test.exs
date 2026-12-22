# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AIHeldTurnsWorkflowTest do
  @moduledoc """
  The steps of several model calls held by a budget midway (#287), in workflows the real engine runs
  against stand-in providers (`MishkaAutomation.Test.AI`):

    * an agent held between two turns waits, and the woken step makes the next turn: no turn is
      asked or billed twice, and a tool that ran does not run again;
    * a comparison with one candidate held keeps the other's answer, and the wake asks only the held
      one; held twice, it waits twice; its judge waits the same way, its first verdict kept.

  Every call may cost $1: at most 100 tokens out at $10,000 a million. The engine's jobs are drained
  in the test (`MishkaAutomation.Test.Engine.drain/1`).
  """
  # The step types, the hub's test tools and the stand-ins' providers are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  require Ash.Query

  alias MishkaAutomation.{Budget, Run, Usage, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Test.Hooks.HubOperations
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  setup :automation_site

  defp provider!(ctx, job) do
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["#{job}-model"],
      job: job,
      fallback: false,
      prices: %{"#{job}-model" => {"0", "10000"}}
    )

    stand_in
  end

  defp billed(text), do: {:text, text, usage: %{in: 10, out: 100}}

  defp run!(ctx, type, settings) do
    draft = %{
      "meta" => %{"name" => "Held"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => type,
          "name" => "Ask",
          "settings" => settings
        }
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)

  defp raise!(ctx, cap) do
    Budget
    |> Ash.Query.filter(scope == :site)
    |> Ash.read_one!(opts(ctx))
    |> Ash.Changeset.for_update(:change, %{cap: cap}, opts(ctx))
    |> Ash.update!()

    drain()
  end

  defp waits(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.map(&{&1.purpose, &1.state})
  end

  defp billed_calls(ctx, run) do
    Usage
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.count!(tenant: ctx.site.id, authorize?: false)
  end

  defp asked(%{port: port} = stand_in, count \\ 0) do
    receive do
      {:ai_stand_in, ^port, _seen} -> asked(stand_in, count + 1)
    after
      0 -> count
    end
  end

  test "an agent held between two turns goes on with the next one", ctx do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    read = Tools.of("hub_test:project:read")
    {:ok, _policy} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, read, :alone)
    stand_in = provider!(ctx, "default")
    budget!(ctx.site, cap: 10)
    usage!(ctx.site, cost: "8.99")
    AI.expect_call(stand_in, read_turn())

    run =
      run!(ctx, "ai.agent", %{
        "prompt" => "Read the projects.",
        "tools" => ["hub_test:project:read"],
        "max_tokens" => 100
      })

    assert run.state == :waiting
    assert waits(ctx, run) == [budget: :open]
    first = AI.assert_asked(stand_in)
    assert billed_calls(ctx, run) == 1

    AI.expect_call(stand_in, billed("Read them."))
    raise!(ctx, 20)

    run = reload(ctx, run)
    assert run.state == :succeeded, inspect(run.error)
    assert run.data["steps"]["ask"]["output"]["text"] == "Read them."
    second = AI.assert_asked(stand_in)
    assert List.starts_with?(second.body["messages"], first.body["messages"])
    assert asked(stand_in) == 0
    assert billed_calls(ctx, run) == 2
  end

  # The stand-in's tool call costs $0.05 (5 tokens out).
  defp read_turn, do: {:tool_call, "hub_test-project-read", %{}}

  describe "a comparison" do
    setup ctx do
      %{
        writing: provider!(ctx, "writing"),
        cheap: provider!(ctx, "fast_cheap"),
        judge: provider!(ctx, "judge")
      }
    end

    defp compare!(ctx),
      do:
        run!(ctx, "ai.compare", %{
          "candidates" => [%{"job" => "writing"}, %{"job" => "fast_cheap"}],
          "prompt" => "Write a title.",
          "max_tokens" => 100,
          "judge_max_tokens" => 100,
          "rubric" => "The shortest clear title wins."
        })

    defp verdict(winner, ranking),
      do:
        billed(
          JSON.encode!(%{"winner" => winner, "ranking" => ranking, "why" => "The clearest."})
        )

    test "keeps the answers it has, and the wake asks only the held candidate, then the judge",
         ctx do
      budget!(ctx.site, cap: 10)
      usage!(ctx.site, cost: "8.50")
      AI.expect_call(ctx.writing, billed("Elixir 2 is out"))
      AI.expect_call(ctx.cheap, billed("New Elixir"))

      # Both are asked at once, and only one has room: the other is held.
      run = compare!(ctx)
      assert run.state == :waiting
      assert waits(ctx, run) == [budget: :open]
      assert asked(ctx.writing) + asked(ctx.cheap) == 1
      assert billed_calls(ctx, run) == 1

      # Room for the candidate and not for the judge: it waits again.
      raise!(ctx, 11)
      assert reload(ctx, run).state == :waiting
      assert waits(ctx, run) == [budget: :answered, budget: :open]
      assert asked(ctx.writing) + asked(ctx.cheap) == 1
      assert asked(ctx.judge) == 0

      # Its first verdict does not fit, and its second ask is held.
      AI.expect_call(ctx.judge, verdict("A", ["A", "A"]))
      raise!(ctx, 12)
      assert reload(ctx, run).state == :waiting
      assert asked(ctx.judge) == 1

      AI.expect_call(ctx.judge, verdict("B", ["B", "A"]))
      raise!(ctx, 20)
      run = reload(ctx, run)
      assert run.state == :succeeded, inspect(run.error)
      output = run.data["steps"]["ask"]["output"]
      assert output["judged"] == true
      assert output["left_out"] == []
      assert output["winner"]["letter"] == "B"
      assert asked(ctx.judge) == 1
      assert asked(ctx.writing) + asked(ctx.cheap) == 0
      assert billed_calls(ctx, run) == 4
      assert_spent(ctx.site, :site, :month, "12.50")
    end

    test "a candidate held again after its wake keeps waiting, its other answer kept", ctx do
      budget!(ctx.site, cap: 10)
      usage!(ctx.site, cost: "8.50")
      AI.expect_call(ctx.writing, billed("Elixir 2 is out"))
      AI.expect_call(ctx.cheap, billed("New Elixir"))
      run = compare!(ctx)

      [wait] =
        Wait
        |> Ash.Query.filter(run_id == ^run.id and state == :open)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      # Woken with no room, as when others took it first.
      wait
      |> Ash.Changeset.for_update(:release, %{}, tenant: ctx.site.id, authorize?: false)
      |> Ash.update!()

      drain()
      assert reload(ctx, run).state == :waiting
      assert waits(ctx, run) == [budget: :answered, budget: :open]
      assert asked(ctx.writing) + asked(ctx.cheap) == 1

      AI.expect_call(ctx.judge, verdict("A", ["A", "B"]))
      raise!(ctx, 20)
      run = reload(ctx, run)
      assert run.state == :succeeded, inspect(run.error)
      assert run.data["steps"]["ask"]["output"]["judged"] == true
      assert asked(ctx.writing) + asked(ctx.cheap) == 1
      assert billed_calls(ctx, run) == 3
    end
  end
end
