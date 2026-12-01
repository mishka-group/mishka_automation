# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.BranchesTest do
  # `register!/2` rebuilds a global event; the effects table is shared.
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Engine.Data
  alias MishkaAutomation.Test.Work
  alias MishkaCmsCore.Test.Installer

  setup do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.WorkSteps,
        MishkaAutomation.StepTypes.event()
      )

    Work.reset()
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Groups"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  # one attempt: a retry's backoff is a wait, which these tests do not answer
  defp work(id, group),
    do: %{
      "id" => id,
      "type" => "test.work",
      "name" => id,
      "group" => group,
      "retry" => %{"max_attempts" => 1}
    }

  defp together(rules \\ %{}),
    do: %{"key" => "share", "name" => "Share", "mode" => "together", "rules" => rules}

  defp each(rules),
    do: %{
      "key" => "each",
      "name" => "Each",
      "mode" => "for_each",
      "rules" => Map.put(rules, "items", "input.items")
    }

  # first (in order) -> the group -> last (in order), where "last" reads the join's list
  defp workflow!(ctx, group, steps, last \\ nil) do
    draft = %{
      "meta" => %{"name" => "Groups"},
      "trigger" => %{"type" => "manual"},
      "groups" => [
        %{"key" => "before", "name" => "Before"},
        group,
        %{"key" => "after", "name" => "After"}
      ],
      "steps" => [work("first", "before")] ++ steps ++ [last || work("last", "after")],
      "pipes" => [
        %{"from" => "before", "to" => group["key"]},
        %{"from" => group["key"], "to" => "after"}
      ]
    }

    %{project_id: ctx.project.id, draft: draft}
    |> MishkaAutomation.create_workflow!(opts(ctx))
    |> MishkaAutomation.publish_workflow!(opts(ctx))
  end

  defp start!(ctx, workflow, input \\ %{}),
    do: MishkaAutomation.start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))

  # Runs every queued job of both engine queues until none is left.
  defp drain do
    ran =
      for queue <- [:automation, :automation_branches] do
        %{success: success, failure: failure} =
          Oban.drain_queue(queue: queue, with_recursion: true, with_scheduled: true)

        success + failure
      end

    if Enum.sum(ran) > 0, do: drain(), else: :ok
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp branches(ctx, run),
    do:
      ctx
      |> opts()
      |> MishkaAutomation.list_branches!()
      |> Enum.filter(&(&1.run_id == run.id))
      |> Enum.sort_by(& &1.index)

  defp merged(ctx, run, join) do
    %{"output" => output} = reload(ctx, run).data["steps"][join]
    Data.merged(output[Data.branches()], opts(ctx))
  end

  test "together: three branches run as three jobs; the join merges them in fan-out order", ctx do
    run =
      start!(
        ctx,
        workflow!(ctx, together(), [work("a", "share"), work("b", "share"), work("c", "share")])
      )

    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded

    assert Enum.map(merged(ctx, run, "share__join"), &{&1["key"], &1["status"]}) == [
             {"a", "ok"},
             {"b", "ok"},
             {"c", "ok"}
           ]

    assert run.data["steps"]["share__join"]["output"]["total"] == 3
    assert run.data["steps"]["last"]["outcome"] == "ok"
    # first, fan-out, a, b, c, join, last
    assert run.steps_done == 7
  end

  test "a later step reads the merged list like any output", ctx do
    check = %{
      "id" => "last",
      "group" => "after",
      "type" => "condition",
      "name" => "Check",
      "settings" => %{
        "rules" => [
          %{"path" => "steps.each__join.output.1.output.item", "op" => "eq", "value" => "20"},
          %{"path" => "steps.each__join.output.1.status", "op" => "eq", "value" => "ok"}
        ]
      }
    }

    run =
      start!(ctx, workflow!(ctx, each(%{}), [work("get", "each")], check), %{"items" => [10, 20]})

    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["last"] == %{"outcome" => "true", "output" => %{"holds" => true}}
  end

  test "together, one fails under the default rule: the join fails the run, the rest is skipped or done",
       ctx do
    workflow =
      workflow!(ctx, together(), [work("a", "share"), work("b", "share"), work("c", "share")])

    run = start!(ctx, workflow, %{"fail_steps" => ["b"]})
    drain()

    run = reload(ctx, run)
    assert run.state == :failed
    assert run.error =~ "Branch b failed"

    assert [{"a", _}, {"b", :failed}, {"c", c}] =
             Enum.map(branches(ctx, run), &{&1.key, &1.state})

    assert c in [:succeeded, :skipped]
    refute Map.has_key?(run.data["steps"], "last")
  end

  test "together, carry on: the failure is handed on and the run goes on", ctx do
    workflow =
      workflow!(ctx, together(%{"on_failure" => "continue"}), [
        work("a", "share"),
        work("b", "share"),
        work("c", "share")
      ])

    run = start!(ctx, workflow, %{"fail_steps" => ["b"]})
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    entries = merged(ctx, run, "share__join")
    assert Enum.map(entries, & &1["status"]) == ["ok", "failed", "ok"]
    assert Enum.at(entries, 1)["error"] =~ "b"
  end

  test "for each with a count of 2 skips the rest, whose steps never run", ctx do
    workflow =
      workflow!(ctx, each(%{"join" => "count", "count" => 2, "max_parallel" => 2}), [
        work("get", "each"),
        work("save", "each")
      ])

    run = start!(ctx, workflow, %{"items" => [10, 20, 30, 40, 50]})
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    entries = merged(ctx, run, "each__join")
    assert Enum.map(entries, & &1["status"]) == ["ok", "ok", "skipped", "skipped", "skipped"]
    assert hd(entries)["output"]["item"] == 10

    item_calls = Enum.count(Work.effects(), fn {key, _} -> String.contains?(key, ":g1:") end)
    assert item_calls == 4
  end

  test "for each over an empty list joins at once with an empty list", ctx do
    run = start!(ctx, workflow!(ctx, each(%{}), [work("get", "each")]), %{"items" => []})
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["each__join"]["output"] == []
    assert run.data["steps"]["last"]["outcome"] == "ok"
  end

  test "each item's steps run under its own stable key, and each branch's step runs carry it",
       ctx do
    run = start!(ctx, workflow!(ctx, each(%{}), [work("get", "each")]), %{"items" => [1, 2]})
    drain()

    run = reload(ctx, run)
    assert Work.effects()["#{run.id}:g1:0:get:1"] == 1
    assert Work.effects()["#{run.id}:g1:1:get:1"] == 1

    in_branches =
      ctx
      |> opts()
      |> MishkaAutomation.list_step_runs!()
      |> Enum.filter(&(&1.run_id == run.id and &1.branch_id))

    assert [%{step_id: "get"}, %{step_id: "get"}] = in_branches
  end

  test "an item that fails fails the join by default", ctx do
    run =
      start!(ctx, workflow!(ctx, each(%{"max_parallel" => 1}), [work("get", "each")]), %{
        "items" => [1, %{"fail" => true}, 3]
      })

    drain()

    run = reload(ctx, run)
    assert run.state == :failed
    assert Enum.map(branches(ctx, run), & &1.state) == [:succeeded, :failed, :skipped]
  end

  test "a branch's job is reported to telemetry, and the gate's opening and close too", ctx do
    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:mishka_cms, :automation_branch, :stop],
        [:mishka_cms, :automation_gate, :opened],
        [:mishka_cms, :automation_gate, :closed]
      ])

    run = start!(ctx, workflow!(ctx, each(%{}), [work("get", "each")]), %{"items" => [1, 2]})
    drain()
    run_id = run.id

    assert_received {[:mishka_cms, :automation_gate, :opened], ^ref, %{total: 2, window: 10},
                     %{run_id: ^run_id}}

    assert_received {[:mishka_cms, :automation_branch, :stop], ^ref, _,
                     %{run_id: ^run_id, answer: :finished}}

    assert_received {[:mishka_cms, :automation_gate, :closed], ^ref, %{ok: 2},
                     %{run_id: ^run_id, closed_as: :succeeded}}
  end
end
