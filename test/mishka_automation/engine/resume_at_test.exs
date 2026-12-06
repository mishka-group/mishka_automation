# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ResumeAtTest do
  @moduledoc """
  A run goes on at a chosen step: a step that asks for changes sends its run back
  (`MishkaAutomation.Engine.Walk`), and a run that has not started begins at another step
  (`MishkaAutomation.Engine.Advance.resume_at/3`, "Run again from this step"). A send-back counts
  against the loop cap (`loops.default`, 2) and says "Sent back to"; a start somewhere else is no
  round and says "Started again from". The steps before the chosen one are not run.
  """

  # `register!/2` rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Engine.Advance
  alias MishkaAutomation.Test.Work
  alias MishkaCmsCore.Test.Installer

  setup do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.ReviewSteps,
        MishkaAutomation.Plugins.event(:step_types)
      )

    Work.reset()
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Resume"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp workflow!(ctx, steps) do
    paths =
      steps
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [from, to] -> %{"from" => from["id"], "to" => to["id"]} end)

    draft = %{
      "meta" => %{"name" => "Resume"},
      "trigger" => %{"type" => "manual"},
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => paths
    }

    %{project_id: ctx.project.id, draft: draft}
    |> MishkaAutomation.create_workflow!(opts(ctx))
    |> MishkaAutomation.publish_workflow!(opts(ctx))
  end

  defp step(id, type \\ "test.work"), do: %{"id" => id, "type" => type, "name" => id}

  defp calls(run, step),
    do:
      Enum.count(Work.effects(), fn {key, _n} ->
        String.starts_with?(key, "#{run.id}:#{step}:")
      end)

  test "a run sent back twice refuses the third with the cap's sentence", ctx do
    workflow = workflow!(ctx, [step("draft"), step("review", "test.review")])

    run =
      MishkaAutomation.start_run!(
        %{workflow_id: workflow.id, input: %{"back_to" => "draft"}},
        opts(ctx)
      )

    drain()
    run = MishkaAutomation.get_run!(run.id, opts(ctx))

    assert run.state == :failed
    assert run.error =~ "sent back 2 times"
    assert run.data["sent_back"] == 2
    assert calls(run, "draft") == 3

    resumed =
      run.id
      |> MishkaAutomation.run_journal!(opts(ctx))
      |> Enum.filter(&(&1.kind == "run_resumed"))

    assert Enum.map(resumed, & &1.meta["round"]) == [1, 2]
  end

  test "a run that has not started begins at the chosen step; the steps before it are not run",
       ctx do
    workflow = workflow!(ctx, [step("a"), step("b"), step("c")])
    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))

    assert {:ok, %{current_step_id: "b"}} = Advance.resume_at(run, "b", actor: ctx.admin)
    drain()

    run = MishkaAutomation.get_run!(run.id, opts(ctx))
    assert run.state == :succeeded
    assert {calls(run, "a"), calls(run, "b"), calls(run, "c")} == {0, 1, 1}
    assert run.data["sent_back"] == nil

    kinds = run.id |> MishkaAutomation.run_journal!(opts(ctx)) |> Enum.map(&{&1.kind, &1.message})
    assert {"run_restarted", message} = Enum.find(kinds, &(elem(&1, 0) == "run_restarted"))
    assert message =~ "Started again from b"
    refute Enum.any?(kinds, &(elem(&1, 0) == "run_resumed"))
  end

  test "a step it lacks, or a run already going, is refused; the loop cap is not asked", ctx do
    workflow = workflow!(ctx, [step("a"), step("b")])
    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))

    assert {:error, message} = Advance.resume_at(run, "nope", actor: ctx.admin)
    assert message =~ "no step"

    capped = %{run | data: Map.put(run.data, "sent_back", 2)}
    assert {:ok, %{data: %{"sent_back" => 2}}} = Advance.resume_at(capped, "b", actor: ctx.admin)

    drain()
    done = MishkaAutomation.get_run!(run.id, opts(ctx))
    assert {:error, _not_queued} = Advance.resume_at(done, "b", actor: ctx.admin)
  end
end
