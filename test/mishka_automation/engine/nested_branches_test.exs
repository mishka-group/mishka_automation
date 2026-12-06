# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.NestedBranchesTest do
  # `register!/2` rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Engine.Data
  alias MishkaAutomation.Test.Work
  alias MishkaCmsCore.Test.Installer

  @workflow "admin:dashboard:automation:workflow"

  setup do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.WorkSteps,
        MishkaAutomation.Plugins.event(:step_types)
      )

    Work.reset()
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Nested"}, actor: admin, tenant: site.id)
    publisher = create_user_with_permissions!([@workflow], site_id: site.id)

    MishkaAutomation.add_member!(
      %{project_id: project.id, user_id: publisher.id, role: :publisher},
      actor: admin,
      tenant: site.id
    )

    %{site: site, admin: admin, project: project, publisher: publisher}
  end

  defp opts(ctx, actor \\ nil), do: [actor: actor || ctx.admin, tenant: ctx.site.id]

  defp work(id, group),
    do: %{
      "id" => id,
      "type" => "test.work",
      "name" => id,
      "group" => group,
      "retry" => %{"max_attempts" => 1}
    }

  defp approval(id, group),
    do: %{
      "id" => id,
      "group" => group,
      "type" => "approval",
      "name" => id,
      "settings" => %{"prompt" => "This one?", "answered_by" => ["role:publisher"]}
    }

  # Think (together): the for-each Ask (answer, then critique) and the step search; then Judge
  defp run!(ctx, think_rules, ask_steps, input) do
    draft = %{
      "meta" => %{"name" => "Cluster"},
      "trigger" => %{"type" => "manual"},
      "groups" => [
        %{"key" => "think", "name" => "Think", "mode" => "together", "rules" => think_rules},
        %{
          "key" => "ask",
          "name" => "Ask",
          "mode" => "for_each",
          "parent" => "think",
          "place" => 0,
          "rules" => %{"items" => "input.models", "lane" => "item"}
        },
        %{"key" => "judge", "name" => "Judge"}
      ],
      "steps" => ask_steps ++ [work("search", "think"), work("pick", "judge")],
      "pipes" => [%{"from" => "think", "to" => "judge"}]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp branches(ctx, run),
    do:
      ctx
      |> opts()
      |> MishkaAutomation.list_branches!()
      |> Enum.filter(&(&1.run_id == run.id))

  test "a reasoning cluster: a for-each inside a together group, end to end", ctx do
    run =
      run!(ctx, %{}, [work("answer", "ask"), work("critique", "ask")], %{
        "models" => ["a", "b", "c"]
      })

    assert run.state == :succeeded
    assert run.data["steps"]["pick"]["outcome"] == "ok"

    for item <- 0..2, step <- ["answer", "critique"] do
      assert Work.effects()["#{run.id}:g1:ask:g1:#{item}:#{step}:1"] == 1
    end

    [outer_ask] = ctx |> branches(run) |> Enum.filter(&(&1.key == "ask"))
    inner = ctx |> branches(run) |> Enum.filter(&(&1.parent_id == outer_ask.id))
    assert [2, 2, 2] = Enum.map(inner, & &1.depth)

    entries = Data.merged(run.data["steps"]["think__join"]["output"]["$branches"], opts(ctx))
    assert Enum.map(entries, &{&1["key"], &1["status"]}) == [{"ask", "ok"}, {"search", "ok"}]
  end

  test "the outer count met skips the inner group: its gate is cancelled and its cards close",
       ctx do
    rules = %{"join" => "count", "count" => 1}
    run = run!(ctx, rules, [approval("answer", "ask")], %{"models" => ["a", "b"]})

    assert run.state == :succeeded
    states = ctx |> branches(run) |> Enum.frequencies_by(&{&1.depth, &1.state})
    assert states == %{{1, :succeeded} => 1, {1, :skipped} => 1, {2, :skipped} => 2}

    waits = ctx |> opts() |> MishkaAutomation.list_waits!() |> Enum.filter(&(&1.run_id == run.id))
    assert Enum.all?(waits, &(&1.state == :cancelled))
  end

  test "an approval inside the inner group is answered and the cluster goes on", ctx do
    run = run!(ctx, %{}, [approval("answer", "ask")], %{"models" => ["a"]})
    assert run.state == :waiting

    ctx
    |> opts()
    |> MishkaAutomation.list_waits!()
    |> Enum.find(&(&1.run_id == run.id and &1.state == :open))
    |> MishkaAutomation.answer_wait!(%{"answer" => "approved"}, opts(ctx, ctx.publisher))

    drain()
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
  end

  test "cancelling a run in the middle of a nested group skips every level", ctx do
    run = run!(ctx, %{}, [approval("answer", "ask")], %{"models" => ["a", "b"]})
    {:ok, _} = MishkaAutomation.cancel_run(run, opts(ctx))
    drain()

    assert ctx |> branches(run) |> Enum.reject(&(&1.state in [:skipped, :succeeded])) == []
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :cancelled
  end
end
