# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.BranchWaitsTest do
  # `register!/2` rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  import Ash.Signals.Test
  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Engine.Data
  alias MishkaAutomation.Engine.Signals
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
    project = MishkaAutomation.create_project!(%{name: "Waits"}, actor: admin, tenant: site.id)
    publisher = create_user_with_permissions!([@workflow], site_id: site.id)

    MishkaAutomation.add_member!(
      %{project_id: project.id, user_id: publisher.id, role: :publisher},
      actor: admin,
      tenant: site.id
    )

    %{site: site, admin: admin, project: project, publisher: publisher}
  end

  defp opts(ctx, actor \\ nil), do: [actor: actor || ctx.admin, tenant: ctx.site.id]

  defp engine(ctx),
    do: [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}, authorize?: false]

  defp run!(ctx, rules, steps, items) do
    draft = %{
      "meta" => %{"name" => "Waits"},
      "trigger" => %{"type" => "manual"},
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => Map.put(rules, "items", "input.items")
        }
      ],
      "steps" => steps
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    run =
      MishkaAutomation.start_run!(
        %{workflow_id: workflow.id, input: %{"items" => items}},
        opts(ctx)
      )

    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp approval,
    do: %{
      "id" => "ask",
      "group" => "each",
      "type" => "approval",
      "name" => "Ask",
      "settings" => %{"prompt" => "This one?", "answered_by" => ["role:publisher"]}
    }

  defp open_waits(ctx, run) do
    ctx
    |> opts()
    |> MishkaAutomation.list_waits!()
    |> Enum.filter(&(&1.run_id == run.id and &1.state == :open))
  end

  defp branch_of(ctx, wait), do: Ash.get!(MishkaAutomation.Branch, wait.branch_id, opts(ctx))
  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  test "a for-each with an approval per item: three cards, answered in any order, merged in order",
       ctx do
    run = run!(ctx, %{}, [approval()], ["a", "b", "c"])
    assert run.state == :waiting
    assert run.asked

    waits = ctx |> open_waits(run) |> Enum.sort_by(&branch_of(ctx, &1).index)
    assert [_, _, _] = waits
    assert Enum.all?(waits, & &1.branch_id)

    for {wait, answer} <- Enum.zip(Enum.reverse(waits), ["rejected", "approved", "approved"]) do
      # A refusal carries its reason (#30).
      answer = %{"answer" => answer, "note" => "Checked by hand."}
      MishkaAutomation.answer_wait!(wait, answer, opts(ctx, ctx.publisher))
      drain()
    end

    run = reload(ctx, run)
    assert run.state == :succeeded
    entries = Data.merged(run.data["steps"]["each__join"]["output"]["$branches"], opts(ctx))
    assert Enum.map(entries, & &1["key"]) == ["0", "1", "2"]
    assert Enum.map(entries, & &1["status"]) == ["ok", "ok", "ok"]
  end

  test "a branch's wait wakes its branch, never its run", ctx do
    run = run!(ctx, %{}, [approval()], ["a"])
    [wait] = open_waits(ctx, run)
    branch_id = wait.branch_id

    assert_emits_signal(Signals, :branch_wait_ended, %{branch_id: ^branch_id}, fn ->
      MishkaAutomation.answer_wait!(wait, %{"answer" => "approved"}, opts(ctx, ctx.publisher))
    end)

    assert reload(ctx, run).state == :waiting
    assert branch_of(ctx, wait).state == :ready
  end

  test "a retry's backoff inside a branch is a wait of the branch, and its end tries again",
       ctx do
    step = %{
      "id" => "get",
      "group" => "each",
      "type" => "test.work",
      "name" => "Get",
      "retry" => %{"max_attempts" => 2, "backoff_seconds" => 1}
    }

    run = run!(ctx, %{}, [step], [%{"fail" => true}])
    [wait] = open_waits(ctx, run)
    assert wait.purpose == :retry
    assert branch_of(ctx, wait).state == :waiting

    wait |> Ash.Changeset.for_update(:expire, %{}, engine(ctx)) |> Ash.update!()
    drain()

    assert Work.effects()["#{run.id}:g1:0:get:1"] == 2
    assert reload(ctx, run).state == :failed
  end

  test "an answer for a branch the gate skipped is refused with its sentence and rolled back",
       ctx do
    run = run!(ctx, %{"join" => "count", "count" => 1}, [approval()], ["a", "b"])
    [first, second] = open_waits(ctx, run)

    MishkaAutomation.answer_wait!(first, %{"answer" => "approved"}, opts(ctx, ctx.publisher))
    drain()
    assert reload(ctx, run).state == :succeeded

    assert {:error, error} =
             MishkaAutomation.answer_wait(
               second,
               %{"answer" => "approved"},
               opts(ctx, ctx.publisher)
             )

    assert Exception.message(error) =~ "waiting"
    still = Ash.get!(MishkaAutomation.Wait, second.id, opts(ctx))
    assert still.answer == nil
  end
end
