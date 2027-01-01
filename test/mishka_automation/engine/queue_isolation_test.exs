# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.BlockingSteps do
  @moduledoc false
  def call(%{modules: modules} = data),
    do:
      {:reply,
       %{
         data
         | modules:
             modules ++
               [
                 MishkaAutomation.Engine.QueueIsolationTest.Blocks,
                 MishkaAutomation.Engine.QueueIsolationTest.Thinks
               ]
       }}
end

defmodule MishkaAutomation.Engine.QueueIsolationTest do
  @moduledoc """
  More slow steps than `automation_runs` has slots: every slot holds a step that waits until the
  test lets it go, and meanwhile a schedule's tick, a wait's expiry and an alert's check run on
  `automation`, because a run's steps never take its slots (#139). And more agents than it has slots,
  each waiting for its model on `automation_calls`, never hold up a run that only works (#417).

  Real queues, so the sandbox is off and the rows are committed: the test starts its own Oban
  instance with two slots per queue over the same jobs table, and deletes its site when it ends.
  The instance is isolated (its own notifier and peer), so it hands its queues their jobs at once
  instead of waiting to be elected the node's leader.
  """
  use ExUnit.Case, async: false

  import MishkaAutomation.Test.Case, only: [plug_in: 2]
  import MishkaAutomation.Test.Factory
  import MishkaCmsCore.Test.Factory

  alias MishkaAutomation.{Repo, Wait}

  @oban MishkaAutomation.Engine.QueueIsolationTest.Oban
  @engine %{private: %{ash_oban?: true}}

  defmodule Blocks do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.blocks",
      label: "Blocks",
      summary: "Holds its slot until the test lets it go.",
      kind: :tool,
      effect: :none,
      repeat: :harmless,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(_params, %{run_id: run_id}) do
      send(:persistent_term.get({__MODULE__, :test}), {:blocked, run_id, self()})

      receive do
        :release -> {:ok, %{outcome: "ok", output: %{}}}
      end
    end
  end

  defmodule Thinks do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.thinks",
      label: "Thinks",
      summary: "Waits in the call lane until the test lets it go.",
      kind: :tool,
      effect: :none,
      repeat: :harmless,
      lane: :call,
      outcomes: ["ok"]

    @impl Jido.Action
    defdelegate run(params, context), to: MishkaAutomation.Engine.QueueIsolationTest.Blocks
  end

  setup_all do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)

    on_exit(fn ->
      Repo.query!("DELETE FROM oban_jobs WHERE queue LIKE 'automation%'")
      # the names of the permissions stay: the suite stored them before its first test
      Repo.query!("DELETE FROM user_permissions")
      Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    end)

    :ok
  end

  setup do
    :persistent_term.put({Blocks, :test}, self())
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.BlockingSteps)

    # committed rows outlive the run, so names must not repeat across runs
    u = "#{System.os_time(:microsecond)}#{System.unique_integer([:positive])}"
    site = create_site!(host: "slots#{u}.example.com", name: "Slots #{u}")

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: site.id,
        email: "slots#{u}@example.com"
      )

    on_exit(fn ->
      id = Ecto.UUID.dump!(site.id)

      Repo.query!(
        "DELETE FROM user_permissions WHERE user_id IN (SELECT id FROM users WHERE site_id = $1)",
        [id]
      )

      Repo.query!("DELETE FROM users WHERE site_id = $1", [id])
      Repo.query!("DELETE FROM sites WHERE id = $1", [id])
    end)

    %{site: site, admin: admin, opts: [actor: admin, tenant: site.id]}
  end

  defp workflow!(ctx, type) do
    project = create_project!(%{name: type}, ctx.opts)

    draft = %{
      "meta" => %{"name" => "Slow"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "slow",
          "group" => "main",
          "type" => type,
          "name" => "Slow",
          "retry" => %{"max_attempts" => 1}
        }
      ]
    }

    published_workflow!(%{project_id: project.id, draft: draft}, ctx.opts)
  end

  defp due_schedule!(ctx) do
    live =
      live_workflow(%{"type" => "schedule", "settings" => %{"cron" => "* * * * *"}},
        site: ctx.site,
        admin: ctx.admin
      )

    [row] = MishkaAutomation.list_triggers!(live.workflow.id, ctx.opts)

    row
    |> Ash.Changeset.for_update(
      :fired,
      %{next_at: DateTime.add(DateTime.utc_now(), -5, :second)},
      context: @engine
    )
    |> Ash.update!()
  end

  defp due_wait!(ctx, run) do
    Wait
    |> Ash.Changeset.for_create(
      :open,
      %{
        run_id: run.id,
        step_id: "slow",
        visit: 1,
        kind: :timer,
        until: DateTime.add(DateTime.utc_now(), -60, :second)
      },
      tenant: ctx.site.id,
      context: @engine,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp alert!(ctx) do
    %{name: "Step errors", source: "step", level: "error", more_than: 2, within: 5}
    |> Map.merge(%{people: [ctx.admin.id], quiet: false})
    |> MishkaAutomation.create_alert!(ctx.opts)
  end

  defp start_queues!(queues) do
    :ok = MishkaAutomation.Engine.ensure_started()

    start_supervised!(
      {Oban,
       name: @oban,
       repo: Repo,
       testing: :disabled,
       notifier: Oban.Notifiers.Isolated,
       peer: Oban.Peers.Isolated,
       plugins: false,
       queues: queues,
       stage_interval: 50}
    )
  end

  test "a run that only works starts at once while more agents think than the run queue has slots",
       ctx do
    thinking = workflow!(ctx, "test.thinks")
    plain = workflow!(ctx, "test.blocks")
    agents = for _n <- 1..5, do: start_run!(%{workflow_id: thinking.id}, ctx.opts).id

    advanced =
      :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_advance, :stop]])

    on_exit(fn -> :telemetry.detach(advanced) end)
    start_queues!(automation: 2, automation_runs: 2, automation_calls: 5)

    steps =
      for id <- agents do
        assert_receive {:blocked, ^id, step}
        step
      end

    # Five of them are out, over the run queue's two slots and the site's four steps at once.
    %{id: id} = start_run!(%{workflow_id: plain.id}, ctx.opts)
    assert_receive {:blocked, ^id, works}

    for step <- [works | steps], do: send(step, :release)

    for id <- [id | agents] do
      assert_receive {[:mishka_cms, :automation_advance, :stop], ^advanced, _took,
                      %{run_id: ^id, state: :succeeded}}
    end
  end

  test "a tick, a wait expiry and an alert check run while every step slot is held", ctx do
    workflow = workflow!(ctx, "test.blocks")
    runs = for _n <- 1..3, do: start_run!(%{workflow_id: workflow.id}, ctx.opts)
    ids = Enum.map(runs, & &1.id)

    jobs = :telemetry_test.attach_event_handlers(self(), [[:oban, :job, :stop]])
    on_exit(fn -> :telemetry.detach(jobs) end)

    advanced =
      :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_advance, :stop]])

    on_exit(fn -> :telemetry.detach(advanced) end)

    start_queues!(automation: 2, automation_runs: 2)

    assert_receive {:blocked, first, first_step}
    assert_receive {:blocked, second, second_step}
    assert first in ids and second in ids
    refute_received {:blocked, _third, _step}

    %Oban.Job{} = AshOban.run_trigger(due_schedule!(ctx), :tick)
    %Oban.Job{} = AshOban.run_trigger(due_wait!(ctx, hd(runs)), :expire)
    %Oban.Job{} = AshOban.run_trigger(alert!(ctx), :check)

    for worker <- ~w(Triggers.Workers.Tick Engine.Workers.Expire Engine.Workers.CheckAlert) do
      worker = "MishkaAutomation." <> worker

      assert_receive {[:oban, :job, :stop], ^jobs, _measurements,
                      %{job: %{worker: ^worker}, state: :success}}
    end

    refute_received {:blocked, _third, _step}

    send(first_step, :release)
    send(second_step, :release)
    [third] = ids -- [first, second]
    assert_receive {:blocked, ^third, third_step}
    send(third_step, :release)

    for id <- ids do
      assert_receive {[:mishka_cms, :automation_advance, :stop], ^advanced, _,
                      %{run_id: ^id, state: :succeeded}}
    end
  end
end
