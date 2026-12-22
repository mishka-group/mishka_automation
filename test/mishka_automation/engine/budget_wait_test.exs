# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.BudgetWaitTest do
  @moduledoc """
  A step that waits for room in a budget (#287), with a step type that asks for it: the run parks
  at the step with no job, goes on from it with no step run twice, waits again when it is held
  again, and the time it waited does not count against its run's limit; its group's own limit and a
  stopped run end the wait.
  """
  # A step type is plugged in on a global event, and its calls are counted in a named table.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.{Repo, RunEvent, Wait}
  alias MishkaAutomation.Test.{Held, Work}

  @opened [:mishka_cms, :automation_wait, :opened]

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.HeldSteps)
    Work.reset()
    Held.reset()
  end

  setup :automation_site

  setup do
    %{held_by: Ash.UUIDv7.generate()}
  end

  @main [%{"key" => "main", "name" => "Main"}]

  defp step(id, type, group \\ "main"),
    do: %{"id" => id, "type" => type, "name" => String.capitalize(id), "group" => group}

  defp start!(ctx, steps, input, attrs \\ %{}) do
    draft =
      Map.merge(
        %{
          "meta" => %{"name" => "Holds"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => @main,
          "steps" => steps
        },
        attrs
      )

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    input = Map.put(input, "held_by", ctx.held_by)
    start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
  end

  defp parked!(ctx, input \\ %{"holds" => 1}, attrs \\ %{}) do
    run =
      start!(
        ctx,
        [step("before", "test.work"), step("ask", "test.held"), step("after", "test.work")],
        input,
        attrs
      )

    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp waits(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(opts(ctx))
  end

  defp engine(ctx),
    do: [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}, authorize?: false]

  defp release(ctx, wait),
    do: wait |> Ash.Changeset.for_update(:release, %{}, engine(ctx)) |> Ash.update()

  defp jobs(run) do
    Oban.Job
    |> Repo.all()
    |> Enum.count(
      &(&1.state in ["available", "scheduled", "executing", "retryable"] and
          &1.args["primary_key"]["id"] == run.id)
    )
  end

  defp lines(ctx, run) do
    RunEvent
    |> Ash.Query.filter(run_id == ^run.id and step_run_id in ^ids(ctx, run))
    |> Ash.Query.sort(seq: :asc)
    |> Ash.read!(opts(ctx))
    |> Enum.map(&unmarked(&1.message))
  end

  defp ids(ctx, run), do: run |> step_runs(opts(ctx)) |> Enum.map(& &1.id)

  # Its limit moved into the past, as if that much time had gone by.
  defp passed!(run) do
    Repo.query!(
      "UPDATE mishka_automation_runs SET deadline_at = now() - interval '1 minute' WHERE id = $1",
      [Ecto.UUID.dump!(run.id)]
    )
  end

  test "it parks at the step with no job and goes on from it, no step run twice", ctx do
    ref = watch_telemetry([@opened])
    run = parked!(ctx)

    assert run.state == :waiting
    assert run.current_step_id == "ask"
    refute run.asked
    assert jobs(run) == 0

    assert [%{state: :open, purpose: :budget, kind: :timer, until: nil} = wait] = waits(ctx, run)
    assert wait.held_by_id == ctx.held_by
    assert Decimal.equal?(wait.held_amount, "1.50")

    run_id = run.id
    assert_received {@opened, ^ref, %{wait_ms: 0}, %{run_id: ^run_id, purpose: :budget}}

    assert {:ok, %{state: :answered}} = release(ctx, wait)
    drain()

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["ask"]["output"]["resume"] == %{"budget" => "room"}
    assert Enum.all?(Work.effects(), fn {_key, times} -> times == 1 end)

    assert [{"before", 1, 1}, {"ask", 1, 1}, {"ask", 1, 1}, {"after", 1, 1}] =
             run |> step_runs(opts(ctx)) |> Enum.map(&{&1.step_id, &1.visit, &1.attempt})

    said = lines(ctx, run)

    assert "Ask: Held: the site's budget of the month is spent. The run keeps its place." in said
    assert "Ask: goes on" in said
    assert Enum.count(said, &(&1 == "Ask: started")) == 1
  end

  test "held again after it woke, it waits again with what it handed on, and a wait ends once",
       ctx do
    run = parked!(ctx, %{"holds" => 3})

    for round <- 1..3 do
      assert [%{state: :open} = wait] = run |> then(&waits(ctx, &1)) |> Enum.filter(&open?/1)
      assert length(waits(ctx, run)) == round
      assert {:ok, _ended} = release(ctx, wait)
      assert {:error, %Ash.Error.Invalid{}} = release(ctx, wait)
      drain()
    end

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["ask"]["output"]["calls"] == 4
    assert run |> then(&waits(ctx, &1)) |> Enum.uniq_by(& &1.key) |> length() == 3

    assert [nil, %{"calls" => 3}] =
             for(%{step_id: "ask"} = row <- step_runs(run, opts(ctx)), do: row.checkpoint)
  end

  test "the time it waits does not count against its run's limit", ctx do
    run = parked!(ctx, %{"holds" => 2}, %{"limits" => %{"max_run_seconds" => 600}})
    [wait] = waits(ctx, run)
    assert wait.run_left_ms in 1..600_000

    passed!(run)
    {:ok, _ended} = release(ctx, wait)
    drain()

    run = reload(ctx, run)
    assert run.state == :waiting
    assert DateTime.diff(run.deadline_at, DateTime.utc_now(), :second) in 1..600

    # A limit that is further away is left as it is.
    {:ok, _ended} = release(ctx, run |> then(&waits(ctx, &1)) |> Enum.find(&open?/1))
    deadline = reload(ctx, run).deadline_at
    assert DateTime.compare(deadline, run.deadline_at) in [:eq, :gt]
    drain()
    assert reload(ctx, run).state == :succeeded
  end

  test "a run with no limit has none after it either", ctx do
    max_seconds = MishkaAutomation.Settings.Defaults.setting_keys().max_seconds
    MishkaCmsCore.Settings.put(max_seconds, 0, site_id: ctx.site.id)

    run = parked!(ctx, %{"holds" => 1}, %{"limits" => %{"max_run_seconds" => 0}})
    assert [%{run_left_ms: nil} = wait] = waits(ctx, run)
    {:ok, _ended} = release(ctx, wait)
    assert reload(ctx, run).deadline_at == nil
  end

  test "stopping the run closes the wait", ctx do
    run = parked!(ctx)
    run |> Ash.Changeset.for_update(:cancel, %{}, opts(ctx)) |> Ash.update!()
    drain()
    assert [%{state: :cancelled} = wait] = waits(ctx, run)
    assert {:error, %Ash.Error.Invalid{}} = release(ctx, wait)
    assert reload(ctx, run).state == :cancelled
  end

  test "a job that runs again after a crash opens no second wait", ctx do
    run = start!(ctx, [step("ask", "test.held")], %{"holds" => 1})
    :ok = crash_after_step(run, ctx.admin)
    drain()

    assert [%{state: :open}] = waits(ctx, run)
    assert reload(ctx, run).state == :waiting
    assert Held.calls("#{run.id}:ask:1") == 1
  end

  describe "in a for-each" do
    defp each!(ctx, items, rules \\ %{}) do
      each = %{
        "key" => "each",
        "name" => "Each",
        "mode" => "for_each",
        "rules" => Map.put(rules, "items", "input.items")
      }

      run =
        start!(ctx, [step("ask", "test.held", "each")], %{"items" => items}, %{"groups" => [each]})

      drain()
      reload(ctx, run)
    end

    test "only the held branch waits: the others end, and the join waits for it", ctx do
      run = each!(ctx, [%{"holds" => 0}, %{"holds" => 1}, %{"holds" => 0}])
      assert run.state == :waiting
      assert [%{branch_id: branch_id} = wait] = waits(ctx, run)

      states =
        MishkaAutomation.Branch
        |> Ash.Query.filter(run_id == ^run.id)
        |> Ash.read!(opts(ctx))
        |> Map.new(&{&1.id, &1.state})

      assert states[branch_id] == :waiting
      assert Enum.count(states, fn {_key, state} -> state == :succeeded end) == 2

      {:ok, _ended} = release(ctx, wait)
      drain()
      assert reload(ctx, run).state == :succeeded
    end

    test "branches held at once give their run the time back once", ctx do
      run = each!(ctx, [%{"holds" => 1}, %{"holds" => 1}, %{"holds" => 1}])
      waits = waits(ctx, run)
      assert [_one, _two, _three] = waits
      passed!(run)

      for wait <- waits, do: {:ok, _ended} = release(ctx, wait)

      most = waits |> Enum.map(& &1.run_left_ms) |> Enum.max()
      left = DateTime.diff(reload(ctx, run).deadline_at, DateTime.utc_now(), :millisecond)
      assert left > 0 and left <= most
    end

    @tag :capture_log
    test "its group's own time limit ends the wait", ctx do
      run = each!(ctx, [%{"holds" => 1}], %{"time_limit_seconds" => 600})
      assert [%{until: %DateTime{}} = wait] = waits(ctx, run)

      Repo.query!(
        "UPDATE mishka_automation_branches SET deadline_at = now() - interval '1 minute' WHERE run_id = $1",
        [Ecto.UUID.dump!(run.id)]
      )

      wait |> Ash.Changeset.for_update(:expire, %{}, engine(ctx)) |> Ash.update!()
      drain()

      branch =
        MishkaAutomation.Branch |> Ash.Query.filter(run_id == ^run.id) |> Ash.read_one!(opts(ctx))

      assert {branch.state, reload(ctx, run).state} == {:skipped, :failed}
      assert Held.calls(wait.key |> String.replace_suffix(":1", "")) == 1
    end
  end

  defp open?(%{state: state}), do: state == :open
end
