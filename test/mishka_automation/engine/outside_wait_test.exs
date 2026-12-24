# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.OutsideWaitTest do
  @moduledoc """
  A step that waits for an answer from outside its run (`MishkaAutomation.Engine.Outside`, #40): one
  answer ends it, once and only from its own site; its time ends it otherwise; it does not use up the
  run's time; each branch ends its own; a stop is told outside; a try in the sandbox waits for
  nobody.
  """
  # A step type is plugged in on a global event.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Engine.Outside
  alias MishkaAutomation.{Repo, RunEvent, Wait}
  alias MishkaAutomation.Test.{AskedOutside, Work}
  alias MishkaAutomationWeb.Builder.Live

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.OutsideSteps)
    Work.reset()
  end

  setup :automation_site

  @main [%{"key" => "main", "name" => "Main"}]

  defp step(id, type, group \\ "main"),
    do: %{"id" => id, "type" => type, "name" => String.capitalize(id), "group" => group}

  defp workflow!(ctx, steps, attrs \\ %{}) do
    draft =
      Map.merge(
        %{
          "meta" => %{"name" => "Asks"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => @main,
          "steps" => steps
        },
        attrs
      )

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  defp parked!(ctx, input \\ %{}, attrs \\ %{}) do
    steps = [step("ask", "test.outside"), step("after", "test.work")]
    workflow = workflow!(ctx, steps, attrs)
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))
  defp key(run, step \\ "ask"), do: "#{run.id}:#{step}:1"

  defp waits(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(opts(ctx))
  end

  defp said(ctx, run) do
    RunEvent
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read!(opts(ctx))
    |> Enum.map(&unmarked(&1.message))
  end

  defp expire!(ctx, wait) do
    wait
    |> Ash.Changeset.for_update(:expire, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.update!()

    drain()
  end

  test "one answer ends it, a second and another site's change nothing", ctx do
    run = parked!(ctx)
    assert %{state: :waiting, current_step_id: "ask"} = run

    assert [%{purpose: :outside, state: :open, outside_for: "a friend"} = wait] = waits(ctx, run)
    assert DateTime.diff(wait.until, DateTime.utc_now(), :hour) in 23..24

    stranger = create_site!()
    assert Outside.done(stranger.id, key(run)) == :none
    assert Outside.done(ctx.site.id, "another") == :none
    assert reload(ctx, run).state == :waiting

    assert Outside.done(ctx.site.id, key(run), %{"said" => "yes"}) == :ok
    assert Outside.done(ctx.site.id, key(run), %{"said" => "no"}) == :none
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["ask"]["output"] == %{"said" => "yes"}
    assert Outside.done(ctx.site.id, key(run)) == :none
    assert Enum.all?(Work.effects(), fn {_key, times} -> times == 1 end)
  end

  test "of two answers in the same moment one counts", ctx do
    run = parked!(ctx)

    answers =
      ["one", "two"]
      |> Enum.map(&Task.async(fn -> Outside.done(ctx.site.id, key(run), %{"said" => &1}) end))
      |> Task.await_many()

    assert Enum.sort(answers) == [:none, :ok]
    drain()
    assert [%{state: :answered}] = waits(ctx, run)
    assert reload(ctx, run).state == :succeeded
  end

  test "its run says for whom it waits", ctx do
    run = parked!(ctx)
    assert "Ask waits for a friend. The run keeps its place." in said(ctx, run)
    opened = Live.overlay(:opened, %{}, %{id: run.workflow_id, actor: ctx.admin})
    assert {:ok, %{run: %{waits_for: {:outside, "a friend"}} = drawn}} = opened
    assert unmarked(Live.line(drawn)) =~ ~s(waits at "Ask" for a friend)
  end

  test "when its time comes first the step goes on by its own way", ctx do
    run = parked!(ctx)
    [wait] = waits(ctx, run)
    expire!(ctx, wait)

    assert reload(ctx, run).data["steps"]["ask"]["outcome"] == "late"
    assert Outside.done(ctx.site.id, key(run)) == :none
  end

  @tag :capture_log
  test "a wait with no end fails its step", ctx do
    run = parked!(ctx, %{"hours" => "no_end"})
    assert run.state == :failed
    assert run.error =~ "with no end"
    assert waits(ctx, run) == []
  end

  test "the time it waits does not count against its run's limit", ctx do
    run = parked!(ctx, %{"hours" => 48}, %{"limits" => %{"max_run_seconds" => 600}})
    [wait] = waits(ctx, run)
    assert DateTime.diff(wait.until, DateTime.utc_now(), :hour) in 47..48

    Repo.query!(
      "UPDATE mishka_automation_runs SET deadline_at = now() - interval '1 hour' WHERE id = $1",
      [Ecto.UUID.dump!(run.id)]
    )

    assert Outside.done(ctx.site.id, key(run)) == :ok
    drain()
    assert reload(ctx, run).state == :succeeded
  end

  test "stopping the run closes it, and its step type hears it once", ctx do
    AskedOutside.tell()
    run = parked!(ctx)
    run |> Ash.Changeset.for_update(:cancel, %{}, opts(ctx)) |> Ash.update!()
    drain()

    assert [%{state: :cancelled, outside_told: true} = wait] = waits(ctx, run)
    assert Outside.done(ctx.site.id, key(run)) == :none
    assert reload(ctx, run).state == :cancelled

    {key, site_id} = {key(run), ctx.site.id}
    assert_received {:outside_closed, ^key, ^site_id}

    AshOban.run_trigger(wait, :tell_outside)
    drain()
    refute_received {:outside_closed, _key, _site_id}
  end

  test "archiving its workflow stops the run, and its step type hears it", ctx do
    AskedOutside.tell()
    run = parked!(ctx)
    workflow = MishkaAutomation.get_workflow!(run.workflow_id, opts(ctx))
    workflow = MishkaAutomation.archive_workflow!(workflow, %{reason: "Replaced"}, opts(ctx))
    MishkaAutomation.Test.Later.minute_later(workflow)

    assert [%{state: :cancelled}] = waits(ctx, run)
    key = key(run)
    assert_received {:outside_closed, ^key, _site_id}
  end

  test "a job that runs again after a crash opens no second wait", ctx do
    workflow = workflow!(ctx, [step("ask", "test.outside")])
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    :ok = crash_after_step(run, ctx.admin)
    drain()

    assert [%{state: :open}] = waits(ctx, run)
    assert Outside.done(ctx.site.id, key(run)) == :ok
    drain()
    assert reload(ctx, run).state == :succeeded
  end

  test "each round of a loop waits for its own answer", ctx do
    again = %{
      "from" => "main",
      "to" => "main",
      "kind" => "loop",
      "max_visits" => 2,
      "at_cap" => "pipe",
      "condition" => %{"value" => "steps.ask.outcome", "is" => "eq", "compared_with" => "ok"}
    }

    pipes = [again, %{"from" => "main", "to" => "end"}]
    groups = @main ++ [%{"key" => "end", "name" => "End"}]
    steps = [step("ask", "test.outside"), step("after", "test.work", "end")]
    workflow = workflow!(ctx, steps, %{"groups" => groups, "pipes" => pipes})
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

    for round <- 1..2 do
      drain()
      assert reload(ctx, run).state == :waiting
      assert Outside.done(ctx.site.id, "#{run.id}:ask:#{round}", %{"round" => round}) == :ok
    end

    drain()
    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["ask"]["output"] == %{"round" => 2}
  end

  test "in a workflow another one runs, both go on with the answer", ctx do
    inner = workflow!(ctx, [step("ask", "test.outside")])
    calls = Map.put(step("call", "flow.subflow"), "settings", %{"workflow_id" => inner.id})
    outer = workflow!(ctx, [calls])
    run = start_run!(%{workflow_id: outer.id}, opts(ctx))
    drain()

    assert reload(ctx, run).state == :waiting

    assert [wait] =
             Wait
             |> Ash.Query.filter(purpose == :outside and state == :open)
             |> Ash.read!(opts(ctx))

    assert wait.run_id != run.id
    assert Outside.done(ctx.site.id, wait.outside_key) == :ok
    drain()
    assert reload(ctx, run).state == :succeeded
  end

  test "in a for-each each branch ends its own", ctx do
    each = %{
      "key" => "each",
      "name" => "Each",
      "mode" => "for_each",
      "rules" => %{"items" => "input.items"}
    }

    workflow = workflow!(ctx, [step("ask", "test.outside", "each")], %{"groups" => [each]})
    input = %{"items" => [1, 2, 3]}
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()

    assert [first | others] = waits(ctx, run)
    assert length(others) == 2
    assert length(Enum.uniq_by([first | others], & &1.outside_key)) == 3

    assert Outside.done(ctx.site.id, first.outside_key) == :ok
    drain()
    assert reload(ctx, run).state == :waiting
    assert run |> then(&waits(ctx, &1)) |> Enum.count(&(&1.state == :open)) == 2

    for wait <- others, do: assert(Outside.done(ctx.site.id, wait.outside_key) == :ok)
    drain()
    assert reload(ctx, run).state == :succeeded
  end

  test "a try in the sandbox takes the sample and waits for nobody", ctx do
    workflow = workflow!(ctx, [step("ask", "test.outside")])
    run = start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx))
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert %{"said" => "a sample", "sample" => true} = run.data["steps"]["ask"]["output"]
    assert waits(ctx, run) == []
  end

  test "a try that runs it for real waits as a run does", ctx do
    real = Map.put(step("ask", "test.outside"), "sandbox", %{"mode" => "run"})
    workflow = workflow!(ctx, [real])
    run = start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx))
    drain()

    assert [%{state: :open}] = waits(ctx, run)
    assert Outside.done(ctx.site.id, key(run), %{"said" => "real"}) == :ok
    drain()
    assert reload(ctx, run).data["steps"]["ask"]["output"]["said"] == "real"
  end
end
