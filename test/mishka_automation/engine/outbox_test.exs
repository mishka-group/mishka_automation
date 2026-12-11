# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.TellingSteps do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Engine.OutboxTest.Tells]}}
end

defmodule MishkaAutomation.Engine.OutboxTest do
  @moduledoc """
  The outbox (`MishkaAutomation.Effect`): a step whose effects are ours answers them, the engine
  writes them once by key with the step's settle and delivers each once, whether the settle is
  written twice or the job is killed after the step ran.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Effect
  alias MishkaAutomation.Engine.Walk

  defmodule Tells do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.tells",
      label: "Tells",
      summary: "Answers two effects and does nothing itself.",
      kind: :tool,
      effect: :undoable,
      repeat: :ours,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(_params, _context),
      do:
        {:ok,
         %{
           outcome: "ok",
           output: %{},
           effects: [%{payload: %{"to" => "ann"}}, %{payload: %{"to" => "bo"}}]
         }}

    @impl MishkaAutomation.StepType
    def deliver(payload, %{key: key}) do
      send(:persistent_term.get({__MODULE__, :test}), {:delivered, payload["to"], key})
      :ok
    end
  end

  @written [:mishka_cms, :automation_effect, :written]
  @delivered [:mishka_cms, :automation_effect, :delivered]
  @engine [context: %{private: %{ash_oban?: true}}, authorize?: false]

  setup do
    :persistent_term.put({Tells, :test}, self())
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.TellingSteps)
  end

  setup :automation_site

  defp workflow!(ctx) do
    draft = %{
      "meta" => %{"name" => "Tell"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "G"}],
      "steps" => [%{"id" => "tell", "group" => "g", "type" => "test.tells", "name" => "Tell"}]
    }

    %{project_id: ctx.project.id, draft: draft}
    |> create_workflow!(opts(ctx))
    |> MishkaAutomation.publish_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp effects(ctx, run),
    do:
      Effect
      |> Ash.read!(Keyword.put(@engine, :tenant, ctx.site.id))
      |> Enum.filter(&(&1.run_id == run.id))
      |> Enum.sort_by(& &1.key)

  test "a step's effects are written with its settle and each delivered once", ctx do
    ref = watch_telemetry([@written, @delivered])
    run = start_run!(%{workflow_id: workflow!(ctx).id}, opts(ctx))
    drain()

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
    [step_run] = step_runs(run, opts(ctx))

    assert [%{key: first, state: :delivered}, %{key: second, state: :delivered}] =
             effects(ctx, run)

    assert first == step_run.key
    assert second == step_run.key <> ":2"

    assert_received {:delivered, "ann", ^first}
    assert_received {:delivered, "bo", ^second}
    assert_received {@written, ^ref, %{count: 2}, %{kind: "test.tells"}}
    assert_received {@delivered, ^ref, %{count: 1}, _meta}
    assert_received {@delivered, ^ref, %{count: 1}, _meta}

    # the settle written once more (a job run again) writes no row and queues no delivery
    state = %{opts: [tenant: ctx.site.id, actor: ctx.admin] ++ @engine}
    effects = [%{payload: %{"to" => "ann"}}, %{payload: %{"to" => "bo"}}]
    Walk.settle!(state, step_run, %{state: :succeeded, outcome: "ok", ran_ms: 0}, effects)
    drain()

    assert length(effects(ctx, run)) == 2
    assert_received {@written, ^ref, %{count: 0}, _meta}
    refute_received {:delivered, _to, _key}
  end

  @tag :capture_log
  test "a job killed after its step ran runs it again and delivers each effect once", ctx do
    run = start_run!(%{workflow_id: workflow!(ctx).id}, opts(ctx))
    handler = "outbox-killed-#{inspect(self())}"

    :ok =
      :telemetry.attach(
        handler,
        [:mishka_cms, :automation_piece, :stop],
        fn _event, _measurements, _metadata, test ->
          if self() != test, do: Process.exit(self(), :kill)
        end,
        self()
      )

    {:ok, job} =
      Task.Supervisor.start_child(MishkaAutomation.Engine.Steps, fn ->
        MishkaAutomation.Engine.Advance.run(run, ctx.admin)
      end)

    watched = Process.monitor(job)
    assert_receive {:DOWN, ^watched, :process, ^job, :killed}
    :telemetry.detach(handler)
    assert effects(ctx, run) == []

    drain()

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
    assert [%{state: :delivered}, %{state: :delivered}] = effects(ctx, run)
    assert_received {:delivered, "ann", _key}
    assert_received {:delivered, "bo", _key}
    refute_received {:delivered, _to, _key}
  end

  @tag :capture_log
  test "an effect whose delivery failed for good keeps the error it failed with",
       ctx do
    run = start_run!(%{workflow_id: workflow!(ctx).id}, opts(ctx))
    drain()
    [effect | _] = effects(ctx, run)

    failed =
      effect
      |> Ash.Changeset.for_update(:fail, %{error: "The receiver is away."}, @engine)
      |> Ash.update!()

    assert %{state: :failed, error: error} = failed
    assert error =~ "away"
  end
end
