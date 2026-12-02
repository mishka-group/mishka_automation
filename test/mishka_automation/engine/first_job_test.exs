# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.FirstJobTest do
  @moduledoc """
  A run has one `:advance` job at a time, whoever queues it (the person's start or the trigger's
  scheduler), and a first job that runs twice (a crash before its last write, then Oban's retry)
  writes nothing twice: one "Run started", one card, one "A card was sent".
  """

  use MishkaAutomation.DataCase, async: false

  import Ecto.Query, only: [from: 2]
  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Engine
  alias MishkaAutomation.Engine.{Advance, Piece}

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "First"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp workflow!(ctx) do
    draft = %{
      "meta" => %{"name" => "Ask first"},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "ask_group", "name" => "Ask"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "ask_group",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
        }
      ]
    }

    %{project_id: ctx.project.id, draft: draft}
    |> MishkaAutomation.create_workflow!(opts(ctx))
    |> MishkaAutomation.publish_workflow!(opts(ctx))
  end

  defp advance_jobs(run) do
    from(job in Oban.Job,
      where:
        job.worker == "MishkaAutomation.Engine.Workers.Advance" and
          fragment("?->'primary_key'->>'id' = ?", job.args, ^run.id) and
          job.state in ["available", "scheduled", "executing", "retryable"]
    )
    |> MishkaAutomation.Repo.all()
  end

  test "the trigger's scheduler adds no second job for a run whose start queued one", ctx do
    run = MishkaAutomation.start_run!(%{workflow_id: workflow!(ctx).id}, opts(ctx))
    assert [_one] = advance_jobs(run)

    AshOban.run_trigger(run, :advance)

    assert [_still_one] = advance_jobs(run)
  end

  test "a first job that runs twice writes its lines and opens its card once", ctx do
    run = MishkaAutomation.start_run!(%{workflow_id: workflow!(ctx).id}, opts(ctx))

    _crashed_before_its_write =
      Advance.run(run, ctx.admin)

    drain()

    run = MishkaAutomation.get_run!(run.id, opts(ctx))
    assert run.state == :waiting

    kinds = run.id |> MishkaAutomation.run_journal!(opts(ctx)) |> Enum.map(& &1.kind)
    assert Enum.count(kinds, &(&1 == "run_started")) == 1
    assert Enum.count(kinds, &(&1 == "wait_opened")) == 1

    waits = ctx |> opts() |> MishkaAutomation.list_waits!() |> Enum.filter(&(&1.run_id == run.id))
    assert [%{state: :open}] = waits

    [step_run] =
      ctx |> opts() |> MishkaAutomation.list_step_runs!() |> Enum.filter(&(&1.run_id == run.id))

    log = step_run.id |> MishkaAutomation.step_log!(opts(ctx)) |> Enum.map(& &1.kind)
    assert Enum.count(log, &(&1 == "step_started")) == 1
  end

  test "a piece another job holds is not answered as a failure: the job raises and Oban tries later" do
    piece = %{
      run_id: "run-#{System.unique_integer([:positive])}",
      step: %{"id" => "check", "type" => "condition", "settings" => %{"rules" => []}},
      visit: 1,
      attempt: 1,
      data: %{}
    }

    :ok = Engine.ensure_started()
    {:ok, ref} = Jido.Durable.ref(Engine.instance(), Piece.durable_id(piece))

    raised =
      :global.trans({{Jido.Durable.Operation, ref}, make_ref()}, fn ->
        fn ->
          try do
            Piece.run(piece)
          rescue
            error -> error
          end
        end
        |> Task.async()
        |> Task.await()
      end)

    assert %Piece.Busy{} = raised
  end
end
