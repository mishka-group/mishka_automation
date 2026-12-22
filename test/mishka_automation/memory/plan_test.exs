# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.PlanTest do
  @moduledoc """
  What may run in memory (#142, `MishkaAutomation.Memory.Plan.findings/3`): one finding a rule for
  a step that waits, one the level gate would ask a person for, a step type that has not said
  `memory: true` (an extension's opts in by itself), a group, a schedule or signal start, a loop
  over its cap, a Lua script that calls an action or Lua turned off, and a retry pause over the
  cap. A plan that does not build is refused; one that builds is kept for its version and read
  once.
  """
  # The step types plugged in and the site's Lua switch are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Memory.{Plan, Run}
  alias MishkaCmsCore.Settings

  @plan [:mishka_cms, :automation_memory, :plan]

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)
  end

  defp rules(steps, edges \\ [], opts \\ []) do
    definition = %{
      "triggers" => Keyword.get(opts, :triggers, [%{"key" => "trigger", "type" => "webhook"}]),
      "groups" => Keyword.get(opts, :groups, []),
      "steps" => steps,
      "edges" => edges,
      "limits" => %{"level" => Keyword.get(opts, :level, 4)}
    }

    definition
    |> Plan.findings(
      Keyword.get(opts, :site_id, Ecto.UUID.generate()),
      Keyword.take(opts, [:retry])
    )
    |> Enum.map(& &1.rule)
  end

  test "the core's memory steps, and an extension's that opts in, have no finding" do
    steps = [
      %{"id" => "c", "type" => "condition", "settings" => %{}},
      %{"id" => "l", "type" => "flow.log", "settings" => %{"message" => "hi"}},
      %{"id" => "s", "type" => "script.lua", "settings" => %{"code" => "return 1"}},
      %{"id" => "h", "type" => "http", "settings" => %{"url" => "https://example.com"}},
      %{"id" => "d", "type" => "delay", "settings" => %{"seconds" => 5}},
      %{"id" => "t", "type" => "test.memory_tries"}
    ]

    assert rules(steps) == []
  end

  test "a step that waits for a person or longer than the cap" do
    assert rules([%{"id" => "a", "type" => "approval"}]) == ["memory_waits"]
    assert rules([%{"id" => "q", "type" => "question"}]) == ["memory_waits"]

    assert rules([%{"id" => "d", "type" => "delay", "settings" => %{"seconds" => 6}}]) ==
             ["memory_waits"]
  end

  test "a step the level gate would ask a person for, at the workflow's level" do
    http = [
      %{
        "id" => "h",
        "type" => "http",
        "settings" => %{"method" => "POST", "url" => "https://example.com"}
      }
    ]

    assert rules(http, [], level: 2) == ["memory_asks"]
    assert rules(http, [], level: 4) == []
  end

  test "a step type that has not said memory: true, or settings it refuses" do
    assert rules([%{"id" => "x", "type" => "test.memory_durable"}]) == ["memory_step_type"]
    assert rules([%{"id" => "n", "type" => "notify"}]) == ["memory_step_type"]

    assert rules([%{"id" => "o", "type" => "test.memory_ours"}]) == ["memory_step_type"]

    assert rules([%{"id" => "h", "type" => "http", "settings" => %{"connection" => "shop"}}]) ==
             []

    assert rules([%{"id" => "d", "type" => "delay", "settings" => %{"mode" => "until"}}]) ==
             ["memory_step_type"]
  end

  test "a together or for-each group, once" do
    assert rules(
             [%{"id" => "a", "type" => "flow.log", "group" => "g"}],
             [],
             groups: [%{"key" => "g", "mode" => "together"}]
           ) == ["memory_group"]

    assert rules([%{"id" => "f", "type" => "for_each"}, %{"id" => "j", "type" => "join"}]) ==
             ["memory_group", "memory_group"]
  end

  test "a schedule or a signal start" do
    triggers = [
      %{"key" => "trigger", "type" => "webhook"},
      %{"key" => "nightly", "type" => "schedule"},
      %{"key" => "called", "type" => "signal"},
      %{"key" => "saved", "type" => "event"}
    ]

    assert rules([], [], triggers: triggers) == ["memory_trigger", "memory_trigger"]
  end

  test "a loop whose cap is over memory.max_loops" do
    steps = [%{"id" => "a", "type" => "flow.log"}]

    assert rules(steps, [%{"from" => "a", "to" => "a", "on" => "ok", "max_visits" => 11}]) ==
             ["memory_loop"]

    assert rules(steps, [%{"from" => "a", "to" => "a", "on" => "ok", "max_visits" => 10}]) == []
  end

  test "a Lua script that calls an action, or any Lua on a site that turned it off" do
    calls = [
      %{
        "id" => "s",
        "type" => "script.lua",
        "settings" => %{"code" => ~s|return automation.runs.list({ fields = { "id" } })|}
      }
    ]

    assert rules(calls) == ["memory_script"]

    site_id = create_site!().id
    {:ok, _off} = Settings.put("automation.scripts.enabled", false, site_id: site_id)

    plain = [%{"id" => "s", "type" => "script.lua", "settings" => %{"code" => "return 1"}}]
    assert rules(plain, [], site_id: site_id) == ["memory_script"]
  end

  test "a step that reads the run's number, which a memory run has none of" do
    log = fn text ->
      [%{"id" => "l", "type" => "flow.log", "settings" => %{"message" => text}}]
    end

    assert rules(log.("Run {{run.number}}")) == ["memory_number"]
    assert rules(log.("Run {{input.number}}")) == []
  end

  test "a step's own retry that pauses longer than the cap" do
    steps = [%{"id" => "t", "type" => "test.memory_tries"}]

    assert rules(steps, [], retry: %{"t" => %{"max_attempts" => 3, "backoff_seconds" => 10}}) ==
             ["memory_retry"]

    assert rules(steps, [], retry: %{"t" => %{"max_attempts" => 3, "backoff_seconds" => 5}}) ==
             []

    assert rules(steps, [], retry: %{"t" => %{"max_attempts" => 1, "backoff_seconds" => 60}}) ==
             []
  end

  test "a plan that does not build is refused, with its findings" do
    assert {:error, [%{rule: "memory_step_type", step: "x"}]} =
             plan([%{"id" => "x", "type" => "test.memory_durable"}])
  end

  test "a plan holds its steps built, its edges by outcome, its entries and the lowest level it runs at" do
    plan =
      plan!(
        [
          %{
            "id" => "h",
            "type" => "http",
            "settings" => %{"method" => "POST", "url" => "https://example.com"}
          },
          %{"id" => "l", "type" => "flow.log", "settings" => %{"message" => "hi"}}
        ],
        [%{"from" => "h", "to" => "l", "on" => "ok"}]
      )

    assert %{module: MishkaAutomation.StepType.Http, tries: 2} = plan.steps["h"]
    assert %{to: "l"} = plan.edges[{"h", "ok"}]
    assert plan.entries == %{"trigger" => "h"}
    assert plan.memory.sample_every == 1000

    # A POST reaches another system, which waits for a person up to level 3 when no confidence
    # source says it is sure (`MishkaAutomation.Trust.Gate`); a GET only reads, alone from level 2.
    assert plan.min_level == 4

    reads =
      plan!([
        %{
          "id" => "h",
          "type" => "http",
          "settings" => %{"method" => "GET", "url" => "https://example.com"}
        }
      ])

    assert reads.min_level == 2
  end

  test "a workflow's superseded plan is retired, and erased one a sweep once its grace has passed" do
    erase_retired()
    ref = watch_telemetry([@plan ++ [:kept], @plan ++ [:erased]])
    workflow_id = Ecto.UUID.generate()
    first = plan!([%{"id" => "t", "type" => "test.memory_tries"}], [], workflow_id: workflow_id)
    second = plan!([%{"id" => "t", "type" => "test.memory_tries"}], [], workflow_id: workflow_id)
    third = plan!([%{"id" => "t", "type" => "test.memory_tries"}], [], workflow_id: workflow_id)
    first_id = first.version_id

    Plan.put(first)
    assert_receive {[_, _, :plan, :kept], ^ref, %{count: 1}, %{version_id: ^first_id}}
    Plan.put(second)
    Plan.put(third)
    assert Plan.sweep(60_000) == 0
    assert %Plan{} = Plan.cached(first.version_id)

    assert Plan.sweep(-1) == 1
    assert_receive {[_, _, :plan, :erased], ^ref, %{count: 1}, %{version_id: ^first_id}}
    assert Plan.cached(first.version_id) == nil
    assert %Plan{} = Plan.cached(second.version_id)

    assert Plan.sweep(-1) == 1
    assert Plan.cached(second.version_id) == nil
    assert %Plan{} = Plan.cached(third.version_id)
    assert Plan.sweep(-1) == 0

    Plan.put(first)
    Plan.put(third)
    assert Plan.sweep(-1) == 1
    assert %Plan{} = Plan.cached(third.version_id)
    assert Plan.cached(first.version_id) == nil
    Plan.put(first)
    assert Plan.sweep(-1) == 1
    assert Plan.cached(third.version_id) == nil
  end

  test "a workflow moved to durable runs retires its plan" do
    erase_retired()
    plan = plan!([%{"id" => "t", "type" => "test.memory_tries"}], [])
    Plan.put(plan)

    Plan.retire(plan.workflow_id)
    assert %Plan{} = Plan.cached(plan.version_id)
    assert Plan.sweep(-1) == 1
    assert Plan.cached(plan.version_id) == nil
  end

  test "a step type prepares its work once, as the plan is built, and a run is handed it" do
    code = "log('adding')\nreturn input().input.n + 1"
    plan = plan!([%{"id" => "s", "type" => "script.lua", "settings" => %{"code" => code}}], [])

    assert {:lua, %Lua.Chunk{}} = plan.steps["s"].prepared
    assert plan.lua?

    assert {:ok, %{output: %{"result" => 2, "log" => ["adding"]}}} =
             Run.walk(plan, %{"n" => 1}, ctx(plan))

    broken =
      plan!(
        [%{"id" => "s", "type" => "script.lua", "settings" => %{"code" => "error('no')"}}],
        []
      )

    assert {:failed, %{error: "The script failed: " <> _why, step: "s"}} =
             Run.walk(broken, %{}, ctx(broken))
  end

  test "a script the Lua parser reads but cannot compile is prepared as nothing, never raised" do
    assert MishkaAutomation.Script.prepare("return 0 # note") == nil
  end

  # Erases what earlier tests retired, so a sweep here meets only this test's plans.
  defp erase_retired, do: if(Plan.sweep(-1) == 1, do: erase_retired())

  test "a memory version's plan is kept as it is published, read again once, and warmed as a node starts" do
    ctx = automation_site(%{})
    {:ok, _on} = Settings.put(MishkaAutomation.Memory.sites_key(), [ctx.site.id])

    draft = %{
      "meta" => %{"name" => "Kept"},
      "triggers" => [%{"type" => "webhook", "settings" => %{"verify" => "none"}}],
      "groups" => [%{"key" => "g", "name" => "G"}],
      "steps" => [
        %{
          "id" => "l",
          "group" => "g",
          "type" => "flow.log",
          "name" => "L",
          "settings" => %{"message" => "hi"}
        }
      ],
      "limits" => %{"run_mode" => "memory"}
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    version_id = workflow.live_version_id
    assert %{run_mode: :memory, live_mode: :memory} = workflow
    assert %Plan{version_id: ^version_id} = Plan.cached(version_id)

    assert :ok = Plan.forget(version_id)
    assert Plan.cached(version_id) == nil

    assert {{:ok, %Plan{}}, ["mishka_automation_versions"]} =
             queries(fn -> Plan.fetch(version_id) end)

    assert %Plan{} = Plan.cached(version_id)
    assert {{:ok, %Plan{}}, []} = queries(fn -> Plan.fetch(version_id) end)

    assert {:error, :not_found} = Plan.fetch(Ecto.UUID.generate())

    assert :ok = Plan.forget(version_id)
    assert {:ok, count} = Plan.warm()
    assert count >= 1
    assert %Plan{version_id: ^version_id} = Plan.cached(version_id)
  end
end
