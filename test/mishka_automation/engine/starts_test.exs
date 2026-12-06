# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StartsTest do
  @moduledoc """
  A workflow with several starts (#99): each run begins at its trigger's entry and walks only
  that trigger's line, keeps the start it began at (`start_key`, `trigger.start` to a step), and
  keeps it when it starts again from a step. A line that joins another (#101) goes on in it at
  the group it enters, without the other line's earlier steps and without waiting for them.
  """

  # `register!/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Test.Work
  alias MishkaAutomation.Trigger

  @engine %{private: %{ash_oban?: true}}

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()
  end

  setup :automation_site

  defp work(id, group),
    do: %{
      "id" => id,
      "group" => group,
      "type" => "test.work",
      "name" => id,
      "retry" => %{"max_attempts" => 1}
    }

  defp when_trigger(from, to, path, value),
    do: %{
      "from" => from,
      "to" => to,
      "kind" => "condition",
      "condition" => %{"value" => path, "is" => "eq", "compared_with" => value}
    }

  # Two lines: orders → pack (or other) from the main schedule, refunds → pay (or keep) from a
  # webhook keyed `refund`. Each line's pipe chooses its way by the trigger the run began at.
  defp two_lines!(ctx) do
    groups =
      Enum.map(~w(orders pack other refunds pay keep), &%{"key" => &1, "name" => &1})

    draft = %{
      "meta" => %{"name" => "Two lines"},
      "triggers" => [
        %{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}},
        %{"type" => "webhook", "key" => "refund", "group" => "refunds"}
      ],
      "groups" => groups,
      "steps" =>
        Enum.map(
          [{"take", "orders"}, {"box", "pack"}, {"odd", "other"}] ++
            [{"back", "refunds"}, {"send", "pay"}, {"hold", "keep"}],
          fn {id, group} -> work(id, group) end
        ),
      "pipes" => [
        when_trigger("orders", "pack", "trigger.start", "trigger"),
        %{"from" => "orders", "to" => "other"},
        when_trigger("refunds", "pay", "trigger.type", "webhook"),
        %{"from" => "refunds", "to" => "keep"}
      ]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  # Line A is a1 → a2 → a3 from the main schedule; line B is b1 from a webhook keyed `refund`,
  # whose last group joins line A at a3.
  defp meeting!(ctx) do
    keys = ~w(a1 a2 a3 b1)

    draft = %{
      "meta" => %{"name" => "Lines meet"},
      "triggers" => [
        %{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}},
        %{"type" => "webhook", "key" => "refund", "group" => "b1"}
      ],
      "groups" => Enum.map(keys, &%{"key" => &1, "name" => &1}),
      "steps" => Enum.map(keys, &work(&1 <> "_step", &1)),
      "pipes" => [
        %{"from" => "a1", "to" => "a2"},
        %{"from" => "a2", "to" => "a3"},
        %{"from" => "b1", "to" => "a3", "kind" => "meet"}
      ]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  defp row(workflow, key, ctx) do
    Trigger
    |> Ash.Query.filter(workflow_id == ^workflow.id and start_key == ^key)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp fire!(row) do
    {:ok, signal} =
      MishkaAutomation.fire_trigger(row, %{}, tenant: row.site_id, context: @engine)

    drain()
    signal
  end

  defp ran(run, ctx) do
    run |> step_runs(opts(ctx)) |> Enum.map(& &1.step_id) |> Enum.reject(&(&1 =~ "__"))
  end

  test "each trigger's run walks only its own line, and takes the way its start chooses", ctx do
    workflow = two_lines!(ctx)

    main = fire!(row(workflow, "trigger", ctx))
    main_run = MishkaAutomation.get_run!(main.run_id, opts(ctx))

    assert {main_run.state, main_run.start_key, main_run.steps_total} ==
             {:succeeded, "trigger", 4}

    assert Enum.sort(ran(main_run, ctx)) == ["box", "take"]

    refund = fire!(row(workflow, "refund", ctx))
    refund_run = MishkaAutomation.get_run!(refund.run_id, opts(ctx))

    assert {refund_run.state, refund_run.start_key, refund_run.steps_total} ==
             {:succeeded, "refund", 4}

    assert Enum.sort(ran(refund_run, ctx)) == ["back", "send"]
  end

  test "a run from a line that joins another goes on there without its earlier steps or a wait",
       ctx do
    workflow = meeting!(ctx)

    refund = fire!(row(workflow, "refund", ctx))
    refund_run = MishkaAutomation.get_run!(refund.run_id, opts(ctx))

    assert {refund_run.state, refund_run.start_key, refund_run.steps_total} ==
             {:succeeded, "refund", 2}

    assert Enum.sort(ran(refund_run, ctx)) == ["a3_step", "b1_step"]

    main = fire!(row(workflow, "trigger", ctx))
    main_run = MishkaAutomation.get_run!(main.run_id, opts(ctx))

    assert {main_run.state, main_run.steps_total} == {:succeeded, 3}
    assert Enum.sort(ran(main_run, ctx)) == ["a1_step", "a2_step", "a3_step"]
  end

  test "a run by hand starts at the main line, or at the start it names", ctx do
    workflow = two_lines!(ctx)

    by_hand = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    assert {by_hand.start_key, by_hand.current_step_id} == {"trigger", "take"}

    named = start_run!(%{workflow_id: workflow.id, start_key: "refund"}, opts(ctx))
    assert {named.start_key, named.current_step_id} == {"refund", "back"}

    drain()
    named = MishkaAutomation.get_run!(named.id, opts(ctx))
    assert Enum.sort(ran(named, ctx)) == ["back", "send"]

    assert {:error, %Ash.Error.Invalid{errors: [%{field: :start_key}]}} =
             MishkaAutomation.start_run(%{workflow_id: workflow.id, start_key: "nope"}, opts(ctx))
  end

  test "a row added on the Triggers tab starts the main line", ctx do
    workflow = two_lines!(ctx)

    {:ok, added} =
      MishkaAutomation.add_trigger(
        %{workflow_id: workflow.id, type: "webhook"},
        opts(ctx)
      )

    signal = fire!(added)
    run = MishkaAutomation.get_run!(signal.run_id, opts(ctx))
    assert run.start_key == "trigger"
    assert Enum.sort(ran(run, ctx)) == ["box", "take"]
  end

  @tag :capture_log
  test "a run started again from its failed step keeps its start", ctx do
    workflow = two_lines!(ctx)

    {:ok, signal} =
      MishkaAutomation.fire_trigger(
        row(workflow, "refund", ctx),
        %{payload: %{"fail_once" => ["send"]}},
        tenant: ctx.site.id,
        context: @engine
      )

    drain()
    failed = MishkaAutomation.get_run!(signal.run_id, opts(ctx))
    assert {failed.state, failed.current_step_id} == {:failed, "send"}

    again = MishkaAutomation.start_run_from!(failed.id, opts(ctx))
    drain()
    again = MishkaAutomation.get_run!(again.id, opts(ctx))

    assert {again.state, again.start_key} == {:succeeded, "refund"}
    assert "take" not in ran(again, ctx)
  end
end
